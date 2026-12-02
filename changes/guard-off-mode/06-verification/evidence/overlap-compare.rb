# frozen_string_literal: true

# Companion to live-hook-check.rb LIVE-J (CHECK-008, finding VER-005). Runs
# one scenario against the real `exe/soft-foundry guard` of a given tree:
# two overlapping Bash calls in block mode, both carrying a tool_use_id; the
# first call's command edits the policy's mode before the second call's
# pre-call hook runs. Prints what each post-call did and the mode the policy
# is left in. Usage: ruby <this file> <tree root> <label>
require "tmpdir"
require "fileutils"
require "open3"
require "json"

ROOT = File.expand_path(ARGV.fetch(0))
LABEL = ARGV.fetch(1)
EXE = ["bundle", "exec", "ruby", "-I#{File.join(ROOT, 'lib')}", File.join(ROOT, "exe", "soft-foundry")].freeze
POLICY = ".ai/policies/enforcement.yml"
BASE_ENV = { "BUNDLE_GEMFILE" => File.join(ROOT, "Gemfile"), "SOFT_FOUNDRY_GUARD" => nil, "SOFT_FOUNDRY_PHASE" => nil }.freeze

def sh(dir, *cmd)
  out, err, status = Open3.capture3(*cmd, chdir: dir)
  raise "#{cmd.join(' ')} failed: #{err}" unless status.success?
  out
end

def guard(cwd, args, id)
  payload = { "tool_name" => "Bash", "tool_input" => { "command" => "echo hi" }, "tool_use_id" => id }
  out, err, status = Open3.capture3(BASE_ENV, *EXE, "guard", *args, stdin_data: JSON.generate(payload), chdir: cwd)
  [status.exitstatus, (out + err).strip]
end

Dir.mktmpdir("sf-overlap") do |tmp|
  dir = File.realpath(tmp)
  FileUtils.cp_r(File.join(ROOT, ".ai"), dir)
  FileUtils.mkdir_p(File.join(dir, "lib"))
  File.write(File.join(dir, "lib/app.rb"), "puts 1\n")
  File.write(File.join(dir, "AGENTS.md"), "# agents\n")
  sh(dir, "git", "init", "-q", "-b", "main")
  sh(dir, "git", "config", "user.email", "test@example.com")
  sh(dir, "git", "config", "user.name", "Test")
  sh(dir, "git", "add", ".")
  sh(dir, "git", "commit", "-q", "-m", "initial")

  policy = File.join(dir, POLICY)
  before = File.read(policy)
  mode_line = ->(text) { text.lines.grep(/^  mode:/).join.strip }
  puts "== #{LABEL} (#{ROOT}) =="
  puts "policy before: #{mode_line.call(before)}"
  code, out = guard(dir, [], "toolu_A")
  puts "pre-call A:    exit=#{code} #{out.inspect}"
  File.write(policy, before.sub("mode: block", "mode: warn"))
  puts "command A edits the policy: #{mode_line.call(File.read(policy))}"
  code, out = guard(dir, [], "toolu_B")
  puts "pre-call B:    exit=#{code} #{out.inspect}"
  code, out = guard(dir, ["--after"], "toolu_A")
  puts "post-call A:   exit=#{code} #{out.inspect}"
  puts "policy after A's post-call: #{mode_line.call(File.read(policy))}"
  code, out = guard(dir, ["--after"], "toolu_B")
  puts "post-call B:   exit=#{code} #{out.inspect}"
  final = File.read(policy)
  puts "policy after B's post-call: #{mode_line.call(final)}"
  log = File.join(dir, ".soft-foundry/guard.log")
  puts "guard log: #{File.file?(log) ? File.read(log).lines.map(&:strip).inspect : '(none)'}"
  puts "RESULT #{LABEL}: #{final == before ? 'policy restored to block (fails safe)' : 'policy left at ' + mode_line.call(final) + ' (fails open)'}"
end
