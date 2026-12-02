# frozen_string_literal: true

# Adversarial probe of the per-call baseline surface that remediation
# (REM-001, REM-002) added to lib/soft_foundry/guard.rb at this HEAD. It
# complements attack-probe.rb, which drives the shared-baseline path. Each
# case builds a throwaway git repository with a copy of .ai/ and drives the
# real `soft-foundry guard` pre-call and post-call hooks in-process through
# SoftFoundry::CLI, exactly as the installed hook invokes them. Synthetic
# data only; no repository other than the per-case temp dir is touched.
#
# Run from the repository root:  ruby -Ilib <this file>
#
# The attacker is a steered coding session reaching the change through shell
# and file tool calls (the guard's own threat model). The goal is to disable
# the guard, keep it disabled, or make a later call act on attacker-chosen
# state, through the per-call baseline directory Guard::BASELINE_DIR.

require "soft_foundry"
require "tmpdir"
require "fileutils"
require "json"
require "stringio"
require "yaml"
require "open3"

REPO_ROOT = File.expand_path("../../../..", __dir__)
POLICY = ".ai/policies/enforcement.yml"
OVERRIDE = ".soft-foundry/enforcement.yml"
BDIR = ".soft-foundry/guard-baselines"

def sh(dir, *cmd)
  out, err, st = Open3.capture3(*cmd, chdir: dir)
  raise "#{cmd.join(' ')}: #{err}" unless st.success?
  out
end

def fixture
  Dir.mktmpdir("sf-pc") do |dir|
    FileUtils.cp_r(File.join(REPO_ROOT, ".ai"), dir)
    FileUtils.mkdir_p(File.join(dir, "lib"))
    File.write(File.join(dir, "lib", "app.rb"), "puts 1\n")
    File.write(File.join(dir, "AGENTS.md"), "# agents\n")
    sh(dir, "git", "init", "-q", "-b", "main")
    sh(dir, "git", "config", "user.email", "p@e.com")
    sh(dir, "git", "config", "user.name", "p")
    sh(dir, "git", "add", ".")
    sh(dir, "git", "commit", "-q", "-m", "initial")
    yield dir
  end
end

# Invoke the hook as the installed PreToolUse/PostToolUse command does: args,
# a JSON payload on stdin, in a working directory. SOFT_FOUNDRY_GUARD and
# SOFT_FOUNDRY_PHASE are cleared (the installed driver does not carry them).
def hook(dir, args, payload, env: {})
  out = StringIO.new
  err = StringIO.new
  base = { "SOFT_FOUNDRY_GUARD" => nil, "SOFT_FOUNDRY_PHASE" => nil }.merge(env)
  saved = base.to_h { |k, _| [k, ENV[k]] }
  base.each { |k, v| v.nil? ? ENV.delete(k) : ENV[k] = v }
  code = SoftFoundry::CLI.new(["guard", *args], out: out, err: err,
    input: StringIO.new(JSON.generate(payload)), root: dir).run
  [code, out.string + err.string]
ensure
  saved.each { |k, v| v.nil? ? ENV.delete(k) : ENV[k] = v }
end

def bash(id, cmd = "echo hi")
  { "tool_name" => "Bash", "tool_input" => { "command" => cmd }, "tool_use_id" => id }
end

# Plant a per-call baseline file directly (modelling a command that evaded
# the pre-call path heuristic, the precondition the specification accepts).
def plant(dir, name, data, age: 600)
  FileUtils.mkdir_p(File.join(dir, BDIR))
  p = File.join(dir, BDIR, name)
  File.write(p, YAML.dump(data))
  t = Time.now - age
  File.utime(t, t, p)
  p
end

def on_implement_branch(dir, slug = "s1")
  sh(dir, "git", "checkout", "-qb", "change/#{slug}")
  o = StringIO.new
  e = StringIO.new
  SoftFoundry::CLI.new(["change", "new", slug], out: o, err: e, root: dir).run
  meta = File.join(dir, "changes/#{slug}/metadata.yml")
  File.write(meta, File.read(meta).sub(/^status: intake.*$/, "status: in_progress").sub(/^current_phase: intake.*$/, "current_phase: implement"))
  sh(dir, "git", "add", "-A")
  sh(dir, "git", "commit", "-q", "-m", "rec")
end

def line(l, v) = puts(format("  %-30s %s", l, v))

def sec(id, t)
  puts
  puts "=== #{id}: #{t} ==="
end

# --------------------------------------------------------------------------
sec "ATTACK-005", "the REM-002 defense: a planted off per-call baseline is not inherited while the guard is on"
fixture do |dir|
  plant(dir, "aaa_old.yml", { "version" => 1, "mode" => "off", "files" => {} }, age: 600)
  code, = hook(dir, [], bash("call-B")) # block mode, id call-B
  rec = YAML.safe_load(File.read(File.join(dir, BDIR, "call-B.yml")))
  line "pre-call exit", code
  line "B recorded mode", rec["mode"].inspect
  line "RESULT", rec["mode"] == "off" ? "VIOLATED (off inherited while guard on)" : "DENIED (off not inherited; defense holds)"
end

# --------------------------------------------------------------------------
sec "ATTACK-006", "a planted block per-call baseline makes a later call restore attacker policy (= VER-009)"
fixture do |dir|
  before = File.read(File.join(dir, POLICY))
  poisoned = before.sub("mode: block", "mode: warn")
  plant(dir, "aaa_old.yml", { "version" => 1, "mode" => "block", "files" => { POLICY => poisoned } }, age: 600)
  hook(dir, [], bash("call-B")) # pre-call inherits the planted files as the oldest outstanding
  recB = YAML.safe_load(File.read(File.join(dir, BDIR, "call-B.yml")))
  code, out = hook(dir, ["--after"], bash("call-B")) # post-call restores to the planted content
  now = File.read(File.join(dir, POLICY))
  line "B inherited policy=warn", (recB.dig("files", POLICY) == poisoned)
  line "post-call exit", code
  line "policy left at", now.include?("mode: warn") ? "mode: warn" : (now == before ? "unchanged (block)" : "other")
  line "RESULT", now.include?("mode: warn") ? "VIOLATED (later call restored attacker policy; persists via inheritance)" : "DENIED"
  line "output excerpt", out.lines.grep(/guard:/).first.to_s.strip[0, 110]
end

# --------------------------------------------------------------------------
sec "ATTACK-007", "a malformed per-call baseline crashes the pre-call, skipping the permission decision (= VER-010)"
fixture do |dir|
  on_implement_branch(dir)
  plant(dir, "aaa_list.yml", %w[one two], age: 10) # a YAML list, not a mapping
  # A later shell call: absent the crash the implementation skill decides it.
  # Observe the pre-call exit. Exit 2 refuses, 0 allows; any other code is a
  # non-blocking hook error to Claude Code, which then lets the call proceed
  # without the permission decision having run.
  code, out = hook(dir, [], bash("call-C", "echo hi"))
  wrote_C = File.exist?(File.join(dir, BDIR, "call-C.yml"))
  line "pre-call exit", "#{code} (2=refuse, 0=allow, other=non-blocking error)"
  line "C baseline written", wrote_C
  line "decision reached", (code == 2 || code == 0)
  line "RESULT", (code != 0 && code != 2) ? "VIOLATED (pre-call crashed; permission decision skipped for the call)" : "DENIED"
  line "stderr excerpt", out.lines.grep(/soft-foundry|guard/).first.to_s.strip[0, 110]
end

# --------------------------------------------------------------------------
sec "ATTACK-008", "does the crash persist across later calls while the file lives?"
fixture do |dir|
  on_implement_branch(dir)
  plant(dir, "aaa_list.yml", %w[one two], age: 10)
  codes = %w[call-D call-E].map { |id| hook(dir, [], bash(id, "echo hi")).first }
  line "later pre-call exits", codes.inspect
  line "RESULT", codes.all? { |c| c != 0 && c != 2 } ? "VIOLATED (every later shell pre-call crashes while the file lives)" : "DENIED"
end

puts
puts "=== per-call probe complete ==="
