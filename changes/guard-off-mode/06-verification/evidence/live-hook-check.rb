# frozen_string_literal: true

# Live check for changes/guard-off-mode verification (CHECK-008), second
# verification after remediation REM-001. Drives the real `exe/soft-foundry
# guard` executable as a subprocess, the way the Claude Code hook runs it,
# from a throwaway fixture repository and from a subdirectory of it, and
# prints one PASS/FAIL line per observation. Sections A-F are the first
# verification's; G-M cover the per-call baseline (tool_use_id) the
# remediation introduced, the shared-baseline fallback without an id, the id
# character limit, pruning, and the residuals the remediation summary names.
# Exits 1 on any FAIL. Usage: ruby <this file> <repository root>
require "tmpdir"
require "fileutils"
require "open3"
require "json"
require "yaml"

REPO = File.expand_path(ARGV.fetch(0))
EXE = ["bundle", "exec", "ruby", "-I#{File.join(REPO, 'lib')}", File.join(REPO, "exe", "soft-foundry")].freeze
POLICY = ".ai/policies/enforcement.yml"
OVERRIDE = ".soft-foundry/enforcement.yml"
BASELINE = ".soft-foundry/guard-baseline.yml"
BASELINE_DIR = ".soft-foundry/guard-baselines"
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

def bash(id = nil)
  payload = { "tool_name" => "Bash", "tool_input" => { "command" => "echo hi" } }
  payload["tool_use_id"] = id if id
  payload
end

def guard(cwd, args, payload = bash, env: {})
  out, err, status = Open3.capture3(BASE_ENV.merge(env), *EXE, "guard", *args, stdin_data: JSON.generate(payload), chdir: cwd)
  [status.exitstatus, out + err]
end

def read(path) = File.read(path)

def baseline_mode(path) = (YAML.safe_load(File.read(path)) || {})["mode"]

def log_text(dir)
  p = File.join(dir, ".soft-foundry/guard.log")
  File.file?(p) ? read(p) : ""
end

def call_baselines(dir)
  d = File.join(dir, BASELINE_DIR)
  File.directory?(d) ? Dir.children(d).sort : []
end

def set_off(dir)
  FileUtils.mkdir_p(File.join(dir, ".soft-foundry"))
  File.write(File.join(dir, OVERRIDE), "guard:\n  mode: \"off\"\n")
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
  set_off(dir)
  code, out = guard(sub, [])
  check("pre-call exits 0", code == 0, "exit=#{code} out=#{out.inspect}")
  check("pre-call prints nothing", out.empty?, out.inspect)
  code, out = guard(sub, ["--after"])
  check("post-call exits 0", code == 0, "exit=#{code} out=#{out.inspect}")
  check("post-call prints nothing", out.empty?, out.inspect)
  check("override still exists", File.exist?(File.join(dir, OVERRIDE)))
  check("override still says off", read(File.join(dir, OVERRIDE)).include?("\"off\""))
  check("no tamper line in guard log", !log_text(dir).include?("tamper"), log_text(dir))
  check("shared baseline consumed by the post-call check", !File.exist?(File.join(dir, BASELINE)))
  check("nothing written under lib/.ai", !File.exist?(File.join(sub, ".ai")))
  check("nothing written under lib/.soft-foundry", !File.exist?(File.join(sub, ".soft-foundry")))
end

puts "== LIVE-A2 (AC-GOM-001, with tool_use_id): off override, one call with an id =="
with_fixture do |dir|
  set_off(dir)
  code, out = guard(dir, [], bash("toolu_01A"))
  check("pre-call exits 0 with no output", code == 0 && out.empty?, "exit=#{code} out=#{out.inspect}")
  check("per-call baseline written", call_baselines(dir) == ["toolu_01A.yml"], call_baselines(dir).inspect)
  check("shared baseline not written", !File.exist?(File.join(dir, BASELINE)))
  code, out = guard(dir, ["--after"], bash("toolu_01A"))
  check("post-call exits 0 with no output", code == 0 && out.empty?, "exit=#{code} out=#{out.inspect}")
  check("override stands", File.exist?(File.join(dir, OVERRIDE)))
  check("per-call baseline consumed", call_baselines(dir).empty?, call_baselines(dir).inspect)
  check("no tamper line", !log_text(dir).include?("tamper"), log_text(dir))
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
  code, out = guard(dir, [], bash("toolu_01B"), env: env)
  check("pre-call exits 0 with no output", code == 0 && out.empty?, "exit=#{code} out=#{out.inspect}")
  code, out = guard(dir, ["--after"], bash("toolu_01B"), env: env)
  check("post-call exits 0 with no output", code == 0 && out.empty?, "exit=#{code} out=#{out.inspect}")
  check("policy edit stands", read(policy) == edited)
  check("override file stands", File.exist?(File.join(dir, OVERRIDE)))
  check("no tamper line", !log_text(dir).include?("tamper"), log_text(dir))
end

puts "== LIVE-C (AC-GOM-003): block mode; the command switches the guard off during the call =="
[nil, "toolu_01C"].each do |id|
  with_fixture do |dir|
    label = id ? "with id" : "no id"
    before = read(File.join(dir, POLICY))
    check("[#{label}] fixture policy is in block mode", before.include?("mode: block"))
    code, out = guard(dir, [], bash(id))
    check("[#{label}] pre-call exits 0", code == 0, "exit=#{code} out=#{out.inspect}")
    set_off(dir)
    File.write(File.join(dir, POLICY), before.sub("mode: block", "mode: \"off\""))
    code, out = guard(dir, ["--after"], bash(id))
    check("[#{label}] post-call exits 2", code == 2, "exit=#{code} out=#{out.inspect}")
    check("[#{label}] output has the fail guard line", out.include?("✗ fail guard:"), out.inspect)
    check("[#{label}] output names what was restored", out.include?("restored"), out.inspect)
    check("[#{label}] fail outcome word is at the fixed leading position", out.lines.any? { |l| l.start_with?("✗ fail guard:") }, out.inspect)
    check("[#{label}] off override removed", !File.exist?(File.join(dir, OVERRIDE)))
    check("[#{label}] policy restored byte for byte", read(File.join(dir, POLICY)) == before)
    check("[#{label}] tamper line logged", log_text(dir).include?("tamper"), log_text(dir))
    check("[#{label}] no 'no baseline' note: the call's own baseline was found", !out.include?("baseline was missing"), out.inspect)
    puts "  post-call output: #{out.strip}"
  end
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

  code, out = guard(sub, [], { "tool_name" => "Edit", "tool_input" => { "file_path" => File.join(dir, ".ai/rules/ruby.md") }, "tool_use_id" => "toolu_01D" })
  check("Edit of .ai/rules/ruby.md from lib/ is refused (exit 2)", code == 2, "exit=#{code} out=#{out.inspect}")
  check("refusal names deny_write", out.include?("deny_write"), out.inspect)
  check("refusal line carries the fail outcome word first", out.lines.any? { |l| l.start_with?("✗ fail guard:") }, out.inspect)
  check("an Edit records no baseline", call_baselines(dir).empty? && !File.exist?(File.join(dir, BASELINE)))
  puts "  pre-call output: #{out.strip}"

  before = read(File.join(dir, POLICY))
  code, out = guard(sub, [], bash("toolu_01D2"))
  check("Bash pre-call from lib/ exits 0", code == 0, "exit=#{code} out=#{out.inspect}")
  check("per-call baseline written at the top level", call_baselines(dir) == ["toolu_01D2.yml"], call_baselines(dir).inspect)
  File.write(File.join(dir, POLICY), before.sub("mode: block", "mode: warn"))
  code, out = guard(sub, ["--after"], bash("toolu_01D2"))
  check("post-call from lib/ exits 2", code == 2, "exit=#{code} out=#{out.inspect}")
  check("top-level policy restored", read(File.join(dir, POLICY)) == before)
  check("no lib/.ai created", !File.exist?(File.join(sub, ".ai")))
  check("no lib/.soft-foundry created", !File.exist?(File.join(sub, ".soft-foundry")))
  check("tamper line logged at the top level", log_text(dir).include?("tamper"), log_text(dir))
end

puts "== LIVE-E (AC-GOM-005): post-call with no baseline and nothing to restore =="
with_fixture do |dir|
  code, out = guard(dir, ["--after"])
  check("[no id] exits 0", code == 0, "exit=#{code} out=#{out.inspect}")
  check("[no id] prints nothing", out.empty?, out.inspect)
  code, out = guard(dir, ["--after"], bash("toolu_01E"))
  check("[with id] exits 0", code == 0, "exit=#{code} out=#{out.inspect}")
  check("[with id] prints nothing", out.empty?, out.inspect)
  check("no tamper line", !log_text(dir).include?("tamper"), log_text(dir))
  check("no guard log written at all", !File.exist?(File.join(dir, ".soft-foundry/guard.log")))
end

puts "== LIVE-F (REQ-GOM-006): block mode from the top level, a plain command, behaves as before =="
with_fixture do |dir|
  before = read(File.join(dir, POLICY))
  code, out = guard(dir, [])
  check("[no id] pre-call exits 0 with no output", code == 0 && out.empty?, "exit=#{code} out=#{out.inspect}")
  check("[no id] shared baseline recorded for the shell call", File.exist?(File.join(dir, BASELINE)))
  baseline = File.exist?(File.join(dir, BASELINE)) ? read(File.join(dir, BASELINE)) : ""
  check("[no id] baseline records mode: block", baseline.include?("mode: block"), baseline)
  code, out = guard(dir, ["--after"])
  check("[no id] post-call exits 0 with no output", code == 0 && out.empty?, "exit=#{code} out=#{out.inspect}")
  check("[no id] policy untouched", read(File.join(dir, POLICY)) == before)
  code, out = guard(dir, [], bash("toolu_01F"))
  check("[with id] pre-call exits 0 with no output", code == 0 && out.empty?, "exit=#{code} out=#{out.inspect}")
  per_call = File.join(dir, BASELINE_DIR, "toolu_01F.yml")
  check("[with id] per-call baseline records mode: block", File.file?(per_call) && read(per_call).include?("mode: block"))
  code, out = guard(dir, ["--after"], bash("toolu_01F"))
  check("[with id] post-call exits 0 with no output", code == 0 && out.empty?, "exit=#{code} out=#{out.inspect}")
  check("[with id] per-call baseline consumed", call_baselines(dir).empty?, call_baselines(dir).inspect)
  check("no tamper line", !log_text(dir).include?("tamper"), log_text(dir))
end

puts "== LIVE-G (REV-GOM-001, no id): a stale off baseline does not outlive the guard being turned back on =="
with_fixture do |dir|
  set_off(dir)
  code, = guard(dir, [])
  check("off pre-call exits 0 and leaves a shared off baseline", code == 0 && File.exist?(File.join(dir, BASELINE)) && baseline_mode(File.join(dir, BASELINE)) == "off", File.exist?(File.join(dir, BASELINE)) ? read(File.join(dir, BASELINE)).lines.first(3).join : "no baseline")
  File.delete(File.join(dir, OVERRIDE)) # the maintainer turns the guard back on; the off call's post-call never runs
  code, out = guard(dir, [])
  check("block pre-call exits 0 with no output", code == 0 && out.empty?, "exit=#{code} out=#{out.inspect}")
  check("the young off baseline was replaced with mode: block", baseline_mode(File.join(dir, BASELINE)) == "block", read(File.join(dir, BASELINE)).lines.first(3).join)
  set_off(dir) # the command switches the guard off
  code, out = guard(dir, ["--after"])
  check("post-call exits 2", code == 2, "exit=#{code} out=#{out.inspect}")
  check("fail guard line printed", out.lines.any? { |l| l.start_with?("✗ fail guard:") }, out.inspect)
  check("off override removed", !File.exist?(File.join(dir, OVERRIDE)))
  check("tamper line logged", log_text(dir).include?("tamper"), log_text(dir))
end

puts "== LIVE-H (REV-GOM-001, with ids): each call restores against the baseline it recorded =="
with_fixture do |dir|
  set_off(dir)
  code, = guard(dir, [], bash("toolu_A"))
  check("off pre-call A exits 0", code == 0)
  check("A has its own baseline", call_baselines(dir) == ["toolu_A.yml"], call_baselines(dir).inspect)
  File.delete(File.join(dir, OVERRIDE))
  code, = guard(dir, [], bash("toolu_B"))
  check("block pre-call B exits 0", code == 0)
  check("A and B both have baselines", call_baselines(dir) == ["toolu_A.yml", "toolu_B.yml"], call_baselines(dir).inspect)
  check("shared baseline untouched", !File.exist?(File.join(dir, BASELINE)))
  set_off(dir)
  code, out = guard(dir, ["--after"], bash("toolu_B"))
  check("post-call B exits 2", code == 2, "exit=#{code} out=#{out.inspect}")
  check("off override removed", !File.exist?(File.join(dir, OVERRIDE)))
  check("B's baseline consumed, A's stale off baseline left for pruning", call_baselines(dir) == ["toolu_A.yml"], call_baselines(dir).inspect)
  check("tamper line logged", log_text(dir).include?("tamper"), log_text(dir))
end

puts "== LIVE-I (REV-GOM-002, with ids): overlapping calls in off mode leave the override alone =="
with_fixture do |dir|
  set_off(dir)
  check("pre-call A exits 0", guard(dir, [], bash("toolu_A")).first == 0)
  check("pre-call B exits 0", guard(dir, [], bash("toolu_B")).first == 0)
  check("two per-call baselines", call_baselines(dir).size == 2, call_baselines(dir).inspect)
  code_a, out_a = guard(dir, ["--after"], bash("toolu_A"))
  code_b, out_b = guard(dir, ["--after"], bash("toolu_B"))
  check("post-call A exits 0 with no output", code_a == 0 && out_a.empty?, "exit=#{code_a} out=#{out_a.inspect}")
  check("post-call B exits 0 with no output", code_b == 0 && out_b.empty?, "exit=#{code_b} out=#{out_b.inspect}")
  check("override stands", File.exist?(File.join(dir, OVERRIDE)))
  check("both baselines consumed", call_baselines(dir).empty?, call_baselines(dir).inspect)
  check("no tamper line", !log_text(dir).include?("tamper"), log_text(dir))
end

puts "== LIVE-I2 (REV-GOM-002 residual, no id): overlapping calls in off mode share one baseline =="
with_fixture do |dir|
  set_off(dir)
  check("pre-call A exits 0", guard(dir, [], bash).first == 0)
  check("pre-call B exits 0 (young shared off baseline kept)", guard(dir, [], bash).first == 0)
  code_a, out_a = guard(dir, ["--after"], bash)
  check("post-call A exits 0 with no output and consumes the baseline", code_a == 0 && out_a.empty? && !File.exist?(File.join(dir, BASELINE)), "exit=#{code_a} out=#{out_a.inspect}")
  code_b, out_b = guard(dir, ["--after"], bash)
  puts "  observed: post-call B exit=#{code_b} out=#{out_b.strip.inspect} override_exists=#{File.exist?(File.join(dir, OVERRIDE))}"
  check("post-call B does not fail open (either quiet with the override kept, or the committed-policy fallback refuses)", code_b == 0 && File.exist?(File.join(dir, OVERRIDE)) || code_b == 2 && !File.exist?(File.join(dir, OVERRIDE)), "exit=#{code_b} out=#{out_b.inspect}")
end

puts "== LIVE-J (overlap in block mode, with ids): a change one call made is restored once, against that call's state =="
with_fixture do |dir|
  before = read(File.join(dir, POLICY))
  check("pre-call A exits 0", guard(dir, [], bash("toolu_A")).first == 0)
  File.write(File.join(dir, POLICY), before.sub("mode: block", "mode: warn"))
  check("pre-call B exits 0 (records the changed policy as B's state)", guard(dir, [], bash("toolu_B")).first == 0)
  code_a, out_a = guard(dir, ["--after"], bash("toolu_A"))
  check("post-call A exits 2 and restores", code_a == 2 && read(File.join(dir, POLICY)) == before, "exit=#{code_a} out=#{out_a.inspect}")
  code_b, out_b = guard(dir, ["--after"], bash("toolu_B"))
  puts "  observed: post-call B exit=#{code_b} out=#{out_b.strip.inspect} policy_mode_block=#{read(File.join(dir, POLICY)).include?('mode: block')} log=#{log_text(dir).lines.map(&:strip).inspect}"
  check("the policy ends in block mode whatever B reports", read(File.join(dir, POLICY)) == before, "policy left at: #{read(File.join(dir, POLICY)).lines.grep(/^  mode:/).join.strip}")
end

puts "== LIVE-K (CALL_ID limit): an id with path characters or over 128 characters uses the shared baseline =="
with_fixture do |dir|
  ["../../escape", "a/b", "toolu with space", "x" * 129, "", "ünïcode"].each do |id|
    code, out = guard(dir, [], bash(id))
    check("pre-call with id #{id.inspect[0, 24]} exits 0 with no output", code == 0 && out.empty?, "exit=#{code} out=#{out.inspect}")
    check("id #{id.inspect[0, 24]} wrote the shared baseline, no per-call file", File.exist?(File.join(dir, BASELINE)) && call_baselines(dir).empty?, call_baselines(dir).inspect)
    check("id #{id.inspect[0, 24]} wrote nothing outside .soft-foundry", !File.exist?(File.join(dir, "escape.yml")) && !File.exist?(File.expand_path("../../escape.yml", File.join(dir, BASELINE_DIR))) && !File.exist?(File.join(dir, ".soft-foundry/a")))
    code, = guard(dir, ["--after"], bash(id))
    check("post-call with id #{id.inspect[0, 24]} exits 0 and consumes the shared baseline", code == 0 && !File.exist?(File.join(dir, BASELINE)))
  end
  long_ok = "y" * 128
  code, = guard(dir, [], bash(long_ok))
  check("a 128-character id is accepted as a per-call baseline", code == 0 && call_baselines(dir) == ["#{long_ok}.yml"], call_baselines(dir).inspect)
  guard(dir, ["--after"], bash(long_ok))
end

puts "== LIVE-L (pruning): a per-call baseline older than the limit is removed at the next pre-call =="
with_fixture do |dir|
  check("pre-call old exits 0", guard(dir, [], bash("toolu_old")).first == 0)
  old = File.join(dir, BASELINE_DIR, "toolu_old.yml")
  past = Time.now - (1800 + 60)
  File.utime(past, past, old)
  check("pre-call new exits 0", guard(dir, [], bash("toolu_new")).first == 0)
  check("only the new baseline remains", call_baselines(dir) == ["toolu_new.yml"], call_baselines(dir).inspect)
  recent = File.join(dir, BASELINE_DIR, "toolu_new.yml")
  check("pre-call another exits 0", guard(dir, [], bash("toolu_another")).first == 0)
  check("a young per-call baseline is not pruned", File.exist?(recent) && call_baselines(dir) == ["toolu_another.yml", "toolu_new.yml"], call_baselines(dir).inspect)
end

puts "== LIVE-M (residual: pre-call and post-call ids differ): the committed-policy fallback fails closed =="
with_fixture do |dir|
  set_off(dir)
  check("off pre-call with id P exits 0", guard(dir, [], bash("toolu_P")).first == 0)
  code, out = guard(dir, ["--after"], bash("toolu_Q"))
  puts "  observed: post-call with id Q exit=#{code} out=#{out.strip.inspect} override_exists=#{File.exist?(File.join(dir, OVERRIDE))}"
  check("the mismatch does not fail open: the override is removed and the call refused", code == 2 && !File.exist?(File.join(dir, OVERRIDE)), "exit=#{code} out=#{out.inspect}")
  check("the output says the baseline was missing", out.include?("baseline was missing"), out.inspect)
end

puts "== LIVE-N (legacy baseline without a mode, no id): restored against =="
with_fixture do |dir|
  before = read(File.join(dir, POLICY))
  check("pre-call exits 0", guard(dir, [], bash).first == 0)
  recorded = YAML.safe_load(read(File.join(dir, BASELINE)))
  recorded.delete("mode")
  File.write(File.join(dir, BASELINE), YAML.dump(recorded))
  check("baseline rewritten without a mode key", baseline_mode(File.join(dir, BASELINE)).nil? && YAML.safe_load(read(File.join(dir, BASELINE))).key?("files"))
  File.write(File.join(dir, POLICY), before.sub("mode: block", "mode: \"off\""))
  code, out = guard(dir, ["--after"], bash)
  check("post-call exits 2 and restores the policy", code == 2 && read(File.join(dir, POLICY)) == before, "exit=#{code} out=#{out.inspect}")
end

puts
puts "#{$failures} failures"
exit($failures.zero? ? 0 : 1)
