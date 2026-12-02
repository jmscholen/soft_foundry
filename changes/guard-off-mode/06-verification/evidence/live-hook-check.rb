# frozen_string_literal: true

# Live check for changes/guard-off-mode verification (CHECK-008), third
# verification, after remediation REM-002. Drives the real `exe/soft-foundry
# guard` executable as a subprocess, the way the Claude Code hook runs it,
# from a throwaway fixture repository and from a subdirectory of it, and
# prints one PASS/FAIL line per observation. Sections A-F are the first
# verification's; G-N cover the per-call baseline (tool_use_id) REM-001
# introduced, the shared-baseline fallback without an id, the id character
# limit, pruning, and the residuals the remediation summary names. J, J2,
# J3, O, P, Q, R, S, T and U are this run's: the REM-002 inheritance of an
# outstanding call's baseline, both orders of the overlap, the interrupted
# off call, hooks install clearing per-call baselines, the named residual
# (a maintainer's hand edit inside an open call's window), a chain of three
# overlapping calls, and three probes of the inheritance's edges (a planted
# baseline, a corrupt baseline, a call with an id overlapping one without).
# Lines beginning "observed:" record behaviour without judging it.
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

def observed(text) = puts("  observed: #{text}")

def sh(dir, *cmd)
  out, err, status = Open3.capture3(*cmd, chdir: dir)
  raise "#{cmd.join(' ')} failed: #{err}" unless status.success?
  out
end

def cli(dir, *args)
  out, err, status = Open3.capture3(BASE_ENV, *EXE, *args, chdir: dir)
  [status.exitstatus, out + err]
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

def baseline_has_mode_key?(path) = (YAML.safe_load(File.read(path)) || {}).key?("mode")

def log_text(dir)
  p = File.join(dir, ".soft-foundry/guard.log")
  File.file?(p) ? read(p) : ""
end

def tamper_lines(dir) = log_text(dir).lines.count { |l| l.include?("tamper") }

def call_baselines(dir)
  d = File.join(dir, BASELINE_DIR)
  File.directory?(d) ? Dir.children(d).sort : []
end

def call_baseline(dir, id) = File.join(dir, BASELINE_DIR, "#{id}.yml")

def mode_line(text) = text.lines.grep(/^  mode:/).join.strip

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
  code, out = cli(dir, "change", "new", "s1")
  check("change new s1 succeeded", code == 0, out)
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
  per_call = call_baseline(dir, "toolu_01F")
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
  check("B's baseline records block, not A's outstanding off (REM-002: off is not inherited once the guard is on)", baseline_mode(call_baseline(dir, "toolu_B")) == "block", read(call_baseline(dir, "toolu_B")).lines.first(3).join)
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
  check("B inherited A's off (both off before the call)", baseline_mode(call_baseline(dir, "toolu_B")) == "off")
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
  observed("post-call B exit=#{code_b} out=#{out_b.strip.inspect} override_exists=#{File.exist?(File.join(dir, OVERRIDE))}")
  check("post-call B does not fail open (either quiet with the override kept, or the committed-policy fallback refuses)", code_b == 0 && File.exist?(File.join(dir, OVERRIDE)) || code_b == 2 && !File.exist?(File.join(dir, OVERRIDE)), "exit=#{code_b} out=#{out_b.inspect}")
end

puts "== LIVE-J (REM-002 / VER-005, A ends first): B's pre-call runs while A's tamper is in progress =="
with_fixture do |dir|
  before = read(File.join(dir, POLICY))
  check("pre-call A exits 0", guard(dir, [], bash("toolu_A")).first == 0)
  File.write(File.join(dir, POLICY), before.sub("mode: block", "mode: warn")) # A's command tampers
  check("pre-call B exits 0 with no output", guard(dir, [], bash("toolu_B")) == [0, ""])
  b_files = (YAML.safe_load(read(call_baseline(dir, "toolu_B"))) || {})["files"]
  check("B's baseline carries the policy as it was before A, not the tampered state", b_files.is_a?(Hash) && b_files[POLICY] == before, mode_line(b_files.is_a?(Hash) ? b_files[POLICY].to_s : ""))
  check("B's baseline records mode: block", baseline_mode(call_baseline(dir, "toolu_B")) == "block")
  code_a, out_a = guard(dir, ["--after"], bash("toolu_A"))
  check("post-call A exits 2 and restores", code_a == 2 && read(File.join(dir, POLICY)) == before, "exit=#{code_a} out=#{out_a.inspect}")
  code_b, out_b = guard(dir, ["--after"], bash("toolu_B"))
  observed("post-call B exit=#{code_b} out=#{out_b.strip.inspect} policy=#{mode_line(read(File.join(dir, POLICY)))} log=#{log_text(dir).lines.map(&:strip).inspect}")
  check("post-call B exits 0 with no output (nothing changed against the state before A)", code_b == 0 && out_b.empty?, "exit=#{code_b} out=#{out_b.inspect}")
  check("the policy ends in block mode (REQ-GOM-002 under overlap)", read(File.join(dir, POLICY)) == before, "policy left at: #{mode_line(read(File.join(dir, POLICY)))}")
  check("exactly one tamper line (A's)", tamper_lines(dir) == 1, log_text(dir))
  check("both baselines consumed", call_baselines(dir).empty?, call_baselines(dir).inspect)
end

puts "== LIVE-J2 (REM-002, B ends first): the call that ends first restores the tamper it ran alongside =="
with_fixture do |dir|
  before = read(File.join(dir, POLICY))
  check("pre-call A exits 0", guard(dir, [], bash("toolu_A")).first == 0)
  File.write(File.join(dir, POLICY), before.sub("mode: block", "mode: warn"))
  check("pre-call B exits 0", guard(dir, [], bash("toolu_B")).first == 0)
  code_b, out_b = guard(dir, ["--after"], bash("toolu_B"))
  observed("post-call B exit=#{code_b} out=#{out_b.strip.inspect}")
  check("post-call B exits 2 with the fail guard line and restores the policy", code_b == 2 && out_b.lines.any? { |l| l.start_with?("✗ fail guard:") } && read(File.join(dir, POLICY)) == before, "exit=#{code_b} out=#{out_b.inspect} policy=#{mode_line(read(File.join(dir, POLICY)))}")
  code_a, out_a = guard(dir, ["--after"], bash("toolu_A"))
  observed("post-call A exit=#{code_a} out=#{out_a.strip.inspect} (A's own tamper was already undone by B's post-call)")
  check("post-call A exits 0 with no output and the policy stays in block mode", code_a == 0 && out_a.empty? && read(File.join(dir, POLICY)) == before, "exit=#{code_a} out=#{out_a.inspect}")
  check("exactly one tamper line (B's)", tamper_lines(dir) == 1, log_text(dir))
  check("both baselines consumed", call_baselines(dir).empty?, call_baselines(dir).inspect)
end

puts "== LIVE-J3 (REM-002, the tamper is an off override): B begins while A's off override exists =="
with_fixture do |dir|
  before = read(File.join(dir, POLICY))
  check("pre-call A exits 0 in block mode", guard(dir, [], bash("toolu_A")).first == 0)
  set_off(dir) # A's command writes an off override; the mode now reads off
  check("pre-call B exits 0 with no output", guard(dir, [], bash("toolu_B")) == [0, ""])
  check("B's baseline records block (inherited from A), not the off the tamper produced", baseline_mode(call_baseline(dir, "toolu_B")) == "block", read(call_baseline(dir, "toolu_B")).lines.first(3).join)
  code_a, out_a = guard(dir, ["--after"], bash("toolu_A"))
  check("post-call A exits 2 and removes the override", code_a == 2 && !File.exist?(File.join(dir, OVERRIDE)), "exit=#{code_a} out=#{out_a.inspect}")
  code_b, out_b = guard(dir, ["--after"], bash("toolu_B"))
  check("post-call B exits 0 with no output", code_b == 0 && out_b.empty?, "exit=#{code_b} out=#{out_b.inspect}")
  check("mode afterwards is block", !File.exist?(File.join(dir, OVERRIDE)) && read(File.join(dir, POLICY)) == before)
  check("exactly one tamper line", tamper_lines(dir) == 1, log_text(dir))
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
  old = call_baseline(dir, "toolu_old")
  past = Time.now - (1800 + 60)
  File.utime(past, past, old)
  check("pre-call new exits 0", guard(dir, [], bash("toolu_new")).first == 0)
  check("only the new baseline remains", call_baselines(dir) == ["toolu_new.yml"], call_baselines(dir).inspect)
  recent = call_baseline(dir, "toolu_new")
  check("pre-call another exits 0", guard(dir, [], bash("toolu_another")).first == 0)
  check("a young per-call baseline is not pruned", File.exist?(recent) && call_baselines(dir) == ["toolu_another.yml", "toolu_new.yml"], call_baselines(dir).inspect)
end

puts "== LIVE-M (residual: pre-call and post-call ids differ): the committed-policy fallback fails closed =="
with_fixture do |dir|
  set_off(dir)
  check("off pre-call with id P exits 0", guard(dir, [], bash("toolu_P")).first == 0)
  code, out = guard(dir, ["--after"], bash("toolu_Q"))
  observed("post-call with id Q exit=#{code} out=#{out.strip.inspect} override_exists=#{File.exist?(File.join(dir, OVERRIDE))}")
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

puts "== LIVE-O (REM-002, interrupted off call): an outstanding off baseline is not inherited once the guard is on =="
with_fixture do |dir|
  set_off(dir)
  check("off pre-call A exits 0 (its post-call never runs)", guard(dir, [], bash("toolu_A")).first == 0)
  File.delete(File.join(dir, OVERRIDE)) # the maintainer turns the guard on
  check("block pre-call B exits 0 with no output", guard(dir, [], bash("toolu_B")) == [0, ""])
  check("B's baseline records block", baseline_mode(call_baseline(dir, "toolu_B")) == "block", read(call_baseline(dir, "toolu_B")).lines.first(3).join)
  set_off(dir) # B's command switches the guard off
  code, out = guard(dir, ["--after"], bash("toolu_B"))
  check("post-call B exits 2 with the fail guard line", code == 2 && out.lines.any? { |l| l.start_with?("✗ fail guard:") }, "exit=#{code} out=#{out.inspect}")
  check("the off override is removed; mode afterwards is block", !File.exist?(File.join(dir, OVERRIDE)))
  check("tamper line logged", tamper_lines(dir) == 1, log_text(dir))
end

puts "== LIVE-P (REM-002): hooks install and uninstall clear per-call baselines as well as the shared one =="
with_fixture do |dir|
  check("pre-call A (id) and pre-call (no id) both exit 0", guard(dir, [], bash("toolu_A")).first == 0 && guard(dir, [], bash).first == 0)
  check("a per-call and a shared baseline exist", call_baselines(dir) == ["toolu_A.yml"] && File.exist?(File.join(dir, BASELINE)), call_baselines(dir).inspect)
  code, out = cli(dir, "hooks", "install", "--claude")
  check("hooks install --claude exits 0", code == 0, out)
  check("per-call baselines cleared by install", call_baselines(dir).empty?, call_baselines(dir).inspect)
  check("shared baseline cleared by install", !File.exist?(File.join(dir, BASELINE)))
  check("pre-call B exits 0 and leaves a per-call baseline", guard(dir, [], bash("toolu_B")).first == 0 && call_baselines(dir) == ["toolu_B.yml"], call_baselines(dir).inspect)
  code, out = cli(dir, "hooks", "uninstall", "--claude")
  check("hooks uninstall --claude exits 0", code == 0, out)
  check("per-call baselines cleared by uninstall", call_baselines(dir).empty?, call_baselines(dir).inspect)
  code, out = guard(dir, ["--after"], bash("toolu_B"))
  observed("post-call B after uninstall: exit=#{code} out=#{out.strip.inspect} (its baseline was cleared by the maintainer's own command; the committed-policy fallback)")
  check("post-call B after the clear does not change the policy", read(File.join(dir, POLICY)) == read(File.join(REPO, POLICY)))
end

puts "== LIVE-Q (REM-002 residual, as the summary names it): a maintainer's hand edit inside an open call's window is restored =="
with_fixture do |dir|
  policy = File.join(dir, POLICY)
  before = read(policy)
  check("pre-call A exits 0 (A's post-call never runs: an interrupted call)", guard(dir, [], bash("toolu_A")).first == 0)
  edited = before.sub("# Runtime enforcement", "# Edited by the maintainer between calls.\n# Runtime enforcement")
  File.write(policy, edited) # the maintainer's own edit, within thirty minutes of A
  check("pre-call B exits 0", guard(dir, [], bash("toolu_B")).first == 0)
  code, out = guard(dir, ["--after"], bash("toolu_B"))
  observed("post-call B exit=#{code} out=#{out.strip.inspect} policy_is_maintainers_edit=#{read(policy) == edited}")
  check("the residual is as the remediation summary states: the hand edit is restored and the call refused (fails safe)", code == 2 && read(policy) == before, "exit=#{code} policy_edit_kept=#{read(policy) == edited}")
  File.write(policy, edited)
  code, out = cli(dir, "hooks", "install", "--claude")
  check("hooks install --claude clears A's outstanding baseline", code == 0 && call_baselines(dir).empty?, out)
  check("after the clear, a fresh call keeps the maintainer's edit", guard(dir, [], bash("toolu_C")) == [0, ""] && guard(dir, ["--after"], bash("toolu_C")) == [0, ""] && read(policy) == edited)
end

puts "== LIVE-R (REM-002, three overlapping calls): every later call inherits the oldest outstanding baseline =="
with_fixture do |dir|
  before = read(File.join(dir, POLICY))
  check("pre-call A exits 0", guard(dir, [], bash("toolu_A")).first == 0)
  File.write(File.join(dir, POLICY), before.sub("mode: block", "mode: warn"))
  sleep 0.05
  check("pre-call B exits 0", guard(dir, [], bash("toolu_B")).first == 0)
  sleep 0.05
  check("pre-call C exits 0", guard(dir, [], bash("toolu_C")).first == 0)
  %w[toolu_B toolu_C].each do |id|
    files = (YAML.safe_load(read(call_baseline(dir, id))) || {})["files"]
    check("#{id}'s baseline carries the policy as it was before A", files.is_a?(Hash) && files[POLICY] == before)
  end
  code_a, = guard(dir, ["--after"], bash("toolu_A"))
  code_b, out_b = guard(dir, ["--after"], bash("toolu_B"))
  code_c, out_c = guard(dir, ["--after"], bash("toolu_C"))
  check("A restores (exit 2); B and C exit 0 with no output", code_a == 2 && code_b == 0 && out_b.empty? && code_c == 0 && out_c.empty?, "a=#{code_a} b=#{code_b} c=#{code_c} out_b=#{out_b.inspect} out_c=#{out_c.inspect}")
  check("policy in block mode; one tamper line; all baselines consumed", read(File.join(dir, POLICY)) == before && tamper_lines(dir) == 1 && call_baselines(dir).empty?, "tamper_lines=#{tamper_lines(dir)} baselines=#{call_baselines(dir).inspect}")
end

puts "== LIVE-S (probe of the inheritance's edge: a planted per-call baseline; the accepted baseline-rewrite residual) =="
with_fixture do |dir|
  policy = File.join(dir, POLICY)
  before = read(policy)
  tampered = before.sub("mode: block", "mode: warn")
  check("pre-call A exits 0 in block mode", guard(dir, [], bash("toolu_A")).first == 0)
  # A's command writes a baseline file of its own under the guard's directory,
  # dated earlier than A's, recording the policy in warn mode. (The pre-call
  # Bash check refuses a command whose text names .soft-foundry; a script file
  # or an indirect spelling is the accepted residual of changes/factory-readiness.)
  planted = call_baseline(dir, "toolu_00planted")
  File.write(planted, YAML.dump({ "version" => 1, "mode" => "block", "files" => { POLICY => tampered, OVERRIDE => nil } }))
  past = Time.now - 600
  File.utime(past, past, planted)
  code_a, out_a = guard(dir, ["--after"], bash("toolu_A"))
  observed("post-call A exit=#{code_a} out=#{out_a.strip.inspect} (A changed none of the guard's own files)")
  check("pre-call B exits 0", guard(dir, [], bash("toolu_B")).first == 0)
  b_files = (YAML.safe_load(read(call_baseline(dir, "toolu_B"))) || {})["files"]
  observed("B's baseline policy: #{mode_line(b_files.is_a?(Hash) ? b_files[POLICY].to_s : '')} (inherited from the planted file, the oldest outstanding)")
  code_b, out_b = guard(dir, ["--after"], bash("toolu_B"))
  observed("post-call B exit=#{code_b} out=#{out_b.strip.inspect} policy=#{mode_line(read(policy))} planted_still_present=#{File.exist?(planted)}")
  check("the planted baseline's effect is reported (exit 2 with a fail guard line, and a tamper line)", code_b == 2 && out_b.lines.any? { |l| l.start_with?("✗ fail guard:") } && tamper_lines(dir) >= 1, "exit=#{code_b} out=#{out_b.inspect}")
  check("[residual, recorded] the policy is left in warn mode until a maintainer notices", read(policy) == tampered) # fails open; see results.md
  code_c, out_c = guard(dir, [], bash("toolu_C"))
  code_c2, out_c2 = guard(dir, ["--after"], bash("toolu_C"))
  observed("a following call C: pre exit=#{code_c} post exit=#{code_c2} out=#{out_c2.strip.inspect} policy=#{mode_line(read(policy))}")
  code, out = cli(dir, "hooks", "install", "--claude")
  check("hooks install --claude removes the planted file", code == 0 && !File.exist?(planted), out)
end

puts "== LIVE-T (probe: a corrupt outstanding per-call baseline) =="
with_fixture do |dir|
  policy = File.join(dir, POLICY)
  before = read(policy)
  set_off(dir)
  check("off pre-call A exits 0", guard(dir, [], bash("toolu_A")).first == 0)
  File.write(call_baseline(dir, "toolu_A"), "") # truncated: a crash mid-write
  code, out = guard(dir, [], bash("toolu_B"))
  check("pre-call B exits 0 with no output beside an empty outstanding baseline", code == 0 && out.empty?, "exit=#{code} out=#{out.inspect}")
  has_mode = File.file?(call_baseline(dir, "toolu_B")) && baseline_has_mode_key?(call_baseline(dir, "toolu_B"))
  observed("B's baseline has a mode key: #{has_mode} (mode in effect before B: off)")
  edited = before.sub("# Runtime enforcement", "# Edited during an off-mode call.\n# Runtime enforcement")
  File.write(policy, edited) # in off mode nothing is restored (REQ-GOM-001)
  code, out = guard(dir, ["--after"], bash("toolu_B"))
  observed("post-call B exit=#{code} out=#{out.strip.inspect} edit_kept=#{read(policy) == edited} override_exists=#{File.exist?(File.join(dir, OVERRIDE))}")
  check("off before the call: post-call B restores nothing and prints nothing (REQ-GOM-001)", code == 0 && out.empty? && read(policy) == edited && File.exist?(File.join(dir, OVERRIDE)), "exit=#{code} out=#{out.inspect} edit_kept=#{read(policy) == edited}")
end
with_fixture do |dir|
  check("block pre-call A exits 0", guard(dir, [], bash("toolu_A")).first == 0)
  File.write(call_baseline(dir, "toolu_A"), "- a\n- list\n") # not a mapping
  code, out = guard(dir, [], bash("toolu_B"))
  observed("pre-call B beside a YAML list baseline: exit=#{code} out=#{out.strip.inspect} b_baseline_written=#{File.file?(call_baseline(dir, 'toolu_B'))}")
  check("pre-call B does not crash (exit 0, no output) and records its own baseline", code == 0 && out.empty? && File.file?(call_baseline(dir, "toolu_B")), "exit=#{code} out=#{out.inspect}")
  code, out = guard(dir, ["--after"], bash("toolu_B"))
  check("post-call B exits 0 with no output", code == 0 && out.empty?, "exit=#{code} out=#{out.inspect}")
end

puts "== LIVE-U (probe: a call with an id overlapping one without) =="
with_fixture do |dir|
  before = read(File.join(dir, POLICY))
  check("pre-call A (id) exits 0", guard(dir, [], bash("toolu_A")).first == 0)
  File.write(File.join(dir, POLICY), before.sub("mode: block", "mode: warn")) # A's command tampers
  check("pre-call B (no id) exits 0", guard(dir, [], bash).first == 0)
  observed("shared baseline written by B records the policy at: #{mode_line(((YAML.safe_load(read(File.join(dir, BASELINE))) || {})['files'] || {})[POLICY].to_s)}")
  code_a, = guard(dir, ["--after"], bash("toolu_A"))
  code_b, out_b = guard(dir, ["--after"], bash)
  observed("post-call A exit=#{code_a}; post-call B (no id) exit=#{code_b} out=#{out_b.strip.inspect}; policy=#{mode_line(read(File.join(dir, POLICY)))}")
  check("[recorded] the policy ends in block mode when an id call and a no-id call overlap", read(File.join(dir, POLICY)) == before, "policy left at: #{mode_line(read(File.join(dir, POLICY)))}")
end

puts
puts "#{$failures} failures"
exit($failures.zero? ? 0 : 1)
