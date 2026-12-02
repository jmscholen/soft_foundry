# frozen_string_literal: true

# Live check for changes/guard-off-mode verification (CHECK-007). Drives the
# real `exe/soft-foundry guard` executable as a subprocess, the way the Claude
# Code hook runs it, from a throwaway fixture repository and from a
# subdirectory of it, and prints one PASS/FAIL line per observation. Exits 1
# on any FAIL. Usage: ruby <this file> <repository root>
require "tmpdir"
require "fileutils"
require "open3"
require "json"

REPO = File.expand_path(ARGV.fetch(0))
EXE = ["bundle", "exec", "ruby", "-I#{File.join(REPO, 'lib')}", File.join(REPO, "exe", "soft-foundry")].freeze
POLICY = ".ai/policies/enforcement.yml"
OVERRIDE = ".soft-foundry/enforcement.yml"
BASELINE = ".soft-foundry/guard-baseline.yml"
BASE_ENV = { "BUNDLE_GEMFILE" => File.join(REPO, "Gemfile"), "SOFT_FOUNDRY_GUARD" => nil, "SOFT_FOUNDRY_PHASE" => nil }.freeze

$failures = 0
def check(label, ok, detail = nil)
  puts "#{ok ? 'PASS' : 'FAIL'} #{label}#{detail && !ok ? " -- #{detail}" : ''}"
  $failures += 1 unless ok
end

def sh(dir, *cmd)
  out, err, status = Open3.capture3(*cmd, chdir: dir)
  raise "#{cmd.join(' ')} failed: #{err}" unless status.success?
  out
end

def guard(cwd, args, payload = { "tool_name" => "Bash", "tool_input" => { "command" => "echo hi" } }, env: {})
  out, err, status = Open3.capture3(BASE_ENV.merge(env), *EXE, "guard", *args, stdin_data: JSON.generate(payload), chdir: cwd)
  [status.exitstatus, out + err]
end

def read(path) = File.read(path)

def log_text(dir)
  p = File.join(dir, ".soft-foundry/guard.log")
  File.file?(p) ? read(p) : ""
end

def with_fixture
  Dir.mktmpdir("sf-live") do |dir|
    FileUtils.cp_r(File.join(REPO, ".ai"), dir)
    FileUtils.mkdir_p(File.join(dir, "lib"))
    File.write(File.join(dir, "lib/app.rb"), "puts 1\n")
    File.write(File.join(dir, "AGENTS.md"), "# agents\n")
    sh(dir, "git", "init", "-q", "-b", "main")
    sh(dir, "git", "config", "user.email", "test@example.com")
    sh(dir, "git", "config", "user.name", "Test")
    sh(dir, "git", "config", "gc.auto", "0")
    sh(dir, "git", "add", ".")
    sh(dir, "git", "commit", "-q", "-m", "initial")
    yield File.realpath(dir)
  end
end

puts "== LIVE-A (AC-GOM-001): off override, both hooks run by the real executable from lib/ =="
with_fixture do |dir|
  sub = File.join(dir, "lib")
  FileUtils.mkdir_p(File.join(dir, ".soft-foundry"))
  File.write(File.join(dir, OVERRIDE), "guard:\n  mode: \"off\"\n")
  code, out = guard(sub, [])
  check("pre-call exits 0", code == 0, "exit=#{code} out=#{out.inspect}")
  check("pre-call prints nothing", out.empty?, out.inspect)
  code, out = guard(sub, ["--after"])
  check("post-call exits 0", code == 0, "exit=#{code} out=#{out.inspect}")
  check("post-call prints nothing", out.empty?, out.inspect)
  check("override still exists", File.exist?(File.join(dir, OVERRIDE)))
  check("override still says off", read(File.join(dir, OVERRIDE)).include?("\"off\""))
  check("no tamper line in guard log", !log_text(dir).include?("tamper"), log_text(dir))
  check("baseline consumed by the post-call check", !File.exist?(File.join(dir, BASELINE)))
  check("nothing written under lib/.ai", !File.exist?(File.join(sub, ".ai")))
  check("nothing written under lib/.soft-foundry", !File.exist?(File.join(sub, ".soft-foundry")))
end

puts "== LIVE-B (AC-GOM-002): SOFT_FOUNDRY_GUARD=off with an uncommitted policy edit and a warn override =="
with_fixture do |dir|
  policy = File.join(dir, POLICY)
  edited = read(policy).sub("# Runtime enforcement", "# Edited by the maintainer.\n# Runtime enforcement")
  check("fixture policy header carries the expected marker", edited != read(policy))
  File.write(policy, edited)
  FileUtils.mkdir_p(File.join(dir, ".soft-foundry"))
  File.write(File.join(dir, OVERRIDE), "guard:\n  mode: \"warn\"\n")
  env = { "SOFT_FOUNDRY_GUARD" => "off" }
  code, out = guard(dir, [], env: env)
  check("pre-call exits 0 with no output", code == 0 && out.empty?, "exit=#{code} out=#{out.inspect}")
  code, out = guard(dir, ["--after"], env: env)
  check("post-call exits 0 with no output", code == 0 && out.empty?, "exit=#{code} out=#{out.inspect}")
  check("policy edit stands", read(policy) == edited)
  check("override file stands", File.exist?(File.join(dir, OVERRIDE)))
  check("no tamper line", !log_text(dir).include?("tamper"), log_text(dir))
end

puts "== LIVE-C (AC-GOM-003): block mode; the command switches the guard off during the call =="
with_fixture do |dir|
  before = read(File.join(dir, POLICY))
  check("fixture policy is in block mode", before.include?("mode: block"))
  code, out = guard(dir, [])
  check("pre-call exits 0", code == 0, "exit=#{code} out=#{out.inspect}")
  FileUtils.mkdir_p(File.join(dir, ".soft-foundry"))
  File.write(File.join(dir, OVERRIDE), "guard:\n  mode: \"off\"\n")
  File.write(File.join(dir, POLICY), before.sub("mode: block", "mode: \"off\""))
  code, out = guard(dir, ["--after"])
  check("post-call exits 2", code == 2, "exit=#{code} out=#{out.inspect}")
  check("output has the fail guard line", out.include?("✗ fail guard:"), out.inspect)
  check("output names what was restored", out.include?("restored"), out.inspect)
  check("fail outcome word is at the fixed leading position", out.lines.any? { |l| l.start_with?("✗ fail guard:") }, out.inspect)
  check("off override removed", !File.exist?(File.join(dir, OVERRIDE)))
  check("policy restored byte for byte", read(File.join(dir, POLICY)) == before)
  check("tamper line logged", log_text(dir).include?("tamper"), log_text(dir))
  puts "  post-call output: #{out.strip}"
end

puts "== LIVE-D (AC-GOM-004): change branch at implement; hooks run by the real executable from lib/ =="
with_fixture do |dir|
  sh(dir, "git", "checkout", "-qb", "change/s1")
  out, err, status = Open3.capture3(BASE_ENV, *EXE, "change", "new", "s1", chdir: dir)
  check("change new s1 succeeded", status.success?, out + err)
  meta = File.join(dir, "changes/s1/metadata.yml")
  File.write(meta, read(meta).sub(/^status: intake.*$/, "status: in_progress").sub(/^current_phase: intake.*$/, "current_phase: implement"))
  sh(dir, "git", "add", "-A")
  sh(dir, "git", "commit", "-q", "-m", "record")
  sub = File.join(dir, "lib")

  code, out = guard(sub, [], { "tool_name" => "Edit", "tool_input" => { "file_path" => File.join(dir, ".ai/rules/ruby.md") } })
  check("Edit of .ai/rules/ruby.md from lib/ is refused (exit 2)", code == 2, "exit=#{code} out=#{out.inspect}")
  check("refusal names deny_write", out.include?("deny_write"), out.inspect)
  check("refusal line carries the fail outcome word first", out.lines.any? { |l| l.start_with?("✗ fail guard:") }, out.inspect)
  puts "  pre-call output: #{out.strip}"

  before = read(File.join(dir, POLICY))
  code, out = guard(sub, [])
  check("Bash pre-call from lib/ exits 0", code == 0, "exit=#{code} out=#{out.inspect}")
  File.write(File.join(dir, POLICY), before.sub("mode: block", "mode: warn"))
  code, out = guard(sub, ["--after"])
  check("post-call from lib/ exits 2", code == 2, "exit=#{code} out=#{out.inspect}")
  check("top-level policy restored", read(File.join(dir, POLICY)) == before)
  check("no lib/.ai created", !File.exist?(File.join(sub, ".ai")))
  check("no lib/.soft-foundry created", !File.exist?(File.join(sub, ".soft-foundry")))
  check("tamper line logged at the top level", log_text(dir).include?("tamper"), log_text(dir))
end

puts "== LIVE-E (AC-GOM-005): post-call with no baseline and nothing to restore =="
with_fixture do |dir|
  code, out = guard(dir, ["--after"])
  check("exits 0", code == 0, "exit=#{code} out=#{out.inspect}")
  check("prints nothing", out.empty?, out.inspect)
  check("no tamper line", !log_text(dir).include?("tamper"), log_text(dir))
  check("no guard log written at all", !File.exist?(File.join(dir, ".soft-foundry/guard.log")))
end

puts "== LIVE-F (REQ-GOM-006): block mode from the top level, a plain command, behaves as before =="
with_fixture do |dir|
  before = read(File.join(dir, POLICY))
  code, out = guard(dir, [])
  check("pre-call exits 0 with no output", code == 0 && out.empty?, "exit=#{code} out=#{out.inspect}")
  check("baseline recorded for the shell call", File.exist?(File.join(dir, BASELINE)))
  baseline = File.exist?(File.join(dir, BASELINE)) ? read(File.join(dir, BASELINE)) : ""
  check("baseline records mode: block", baseline.include?("mode: block"), baseline)
  code, out = guard(dir, ["--after"])
  check("post-call exits 0 with no output", code == 0 && out.empty?, "exit=#{code} out=#{out.inspect}")
  check("policy untouched", read(File.join(dir, POLICY)) == before)
  check("no tamper line", !log_text(dir).include?("tamper"), log_text(dir))
end

puts
puts "#{$failures} failures"
exit($failures.zero? ? 0 : 1)
