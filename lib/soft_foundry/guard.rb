# frozen_string_literal: true

require "json"
require "time"
require "yaml"
require "fileutils"
require_relative "control_plane"
require_relative "change_record"
require_relative "git"
require_relative "panel"

module SoftFoundry
  # Runtime enforcement of a skill's declared permissions: a PreToolUse
  # guard a coding shell calls before every file or shell tool. It resolves
  # the active change from the branch, the active skill from the change's
  # status and current phase, expands that skill's permissions.yml through
  # the path groups, and decides whether the tool call stays inside them.
  #
  # The decision is the same in every mode; the mode only decides what the
  # shell is told. `warn` reports and lets the call through, `block`
  # refuses it, `off` says nothing. Every non-allow decision is appended
  # to the machine-local guard log so a warn-mode run leaves a trail.
  class Guard
    Decision = Data.define(:outcome, :reason, :skill, :paths) do # outcome: :allow | :violation
      def violation? = outcome == :violation
    end

    MODES = %w[warn block off].freeze
    DEFAULT_MODE = "warn"
    POLICY = ".ai/policies/enforcement.yml"
    LOCAL = ".soft-foundry/enforcement.yml"
    LOG = ".soft-foundry/guard.log"
    ENV_VAR = "SOFT_FOUNDRY_GUARD"

    # Grok runs this hook from .claude/settings.json in a folder it trusts
    # but sends its own tool names: write and search_replace (file_path),
    # read_file (target_file), run_terminal_command (command).
    WRITE_TOOLS = %w[Edit Write MultiEdit NotebookEdit write search_replace].freeze
    PATCH_TOOLS = %w[apply_patch].freeze # Codex file edits; also reported under Edit/Write with the patch in `command`
    READ_TOOLS = %w[Read read_file].freeze
    SEARCH_TOOLS = %w[Grep Glob].freeze
    SHELL_TOOLS = %w[Bash run_terminal_command].freeze
    PATCH_HEADER = /\A\*\*\* (?:Add File|Update File|Delete File|Move to): (.+?)\s*\z/.freeze

    # The mode in effect: the environment, then the machine-local override,
    # then repository policy, then the default. Returns [mode, source].
    def self.mode(root, env: ENV)
      value = env[ENV_VAR].to_s.strip.downcase
      return [value, "#{ENV_VAR} environment variable"] if MODES.include?(value)
      [[LOCAL, "machine-local override"], [POLICY, "repository policy"]].each do |rel, label|
        path = File.join(root, rel)
        next unless File.file?(path)
        data = YAML.safe_load_file(path) || {}
        value = data.dig("guard", "mode").to_s.strip.downcase
        return [value, "#{label} (#{rel})"] if MODES.include?(value)
      rescue Psych::Exception
        next
      end
      [DEFAULT_MODE, "default"]
    end

    def initialize(root, plane: ControlPlane.new(root), git: Git.new(root), env: ENV)
      @root = File.expand_path(root)
      @plane = plane
      @git = git
      @env = env
    end

    # The change and skill whose permissions apply right now, or nil with
    # the reason nothing applies (no control plane, no branch record, a
    # finished change).
    #
    # A session the runner started names its own phase in SOFT_FOUNDRY_PHASE;
    # that phase's skill applies instead of the record's current_phase, so
    # two concurrent sessions are each held to their own. A marker that does
    # not name a lifecycle phase (or, in a parallel run, an isolated one) is
    # never ignored: `marker_problem` then holds why, and `decide` refuses.
    def active
      @marker_problem = nil
      return [nil, nil, ".ai/ is not installed here"] unless @plane.present?
      return [nil, nil, "not a git repository"] unless @git.repository?
      branch = @git.branch.to_s
      slug = [branch, branch.sub(%r{\Achange/}, "")].uniq.find { |c| File.exist?(File.join(@root, "changes", c, "metadata.yml")) }
      return [nil, nil, "no change record for branch '#{branch}'"] unless slug
      record = ChangeRecord.new(@root, slug, control_plane: @plane)
      status = record.metadata["status"].to_s
      return [record, nil, "change #{slug} is #{status}"] if %w[closed released judged].include?(status)
      if @env.key?(MARKER_ENV)
        marked = marked_phase
        return [record, nil, @marker_problem] unless marked
        return [record, @plane.skill(marked.skill), nil]
      end
      if record.exploring?
        definition = record.track_definition
        return [record, nil, "change #{slug} is exploring but its track names no skill"] unless definition&.skill
        return [record, @plane.skill(definition.skill), nil]
      end
      phase = @plane.phase(record.metadata["current_phase"].to_s)
      return [record, nil, "change #{slug} has current_phase '#{record.metadata['current_phase']}', not a lifecycle phase"] unless phase
      [record, @plane.skill(phase.skill), nil]
    rescue ArgumentError => e
      [nil, nil, e.message]
    end

    MARKER_ENV = "SOFT_FOUNDRY_PHASE"
    PARALLEL_ENV = "SOFT_FOUNDRY_PARALLEL"
    attr_reader :marker_problem

    # The phase named by the session marker, or nil with `marker_problem` set.
    def marked_phase
      value = @env[MARKER_ENV].to_s
      unless value.match?(/\A[a-z_]+\z/) && (phase = @plane.phase(value)) && phase.id == value
        @marker_problem = "#{MARKER_ENV} is #{value.inspect}, which does not name a lifecycle phase; the session marker is set by `soft-foundry phase run` and must match a phase id exactly"
        return nil
      end
      if @env[PARALLEL_ENV].to_s == "1" && !@plane.isolated_phases.include?(phase)
        listed = @plane.isolated_phases.map(&:id)
        @marker_problem = "#{MARKER_ENV} names #{value} in a parallel run, but #{value} is not in isolated_phases (.ai/workflow.yml: #{listed.empty? ? 'none declared' : listed.join(', ')})"
        return nil
      end
      phase
    end

    # Decides one tool call. `tool_input` is the hook payload's tool_input.
    # A panel member's session (SOFT_FOUNDRY_PANEL_MEMBER and _STAGE, set by
    # `phase run --panel`) is narrowed further, never widened.
    def decide(tool_name, tool_input)
      if (staged = own_draft_write(tool_name, tool_input))
        return staged
      end
      decision = decide_by_skill(tool_name, tool_input)
      return decision if decision.violation?
      narrow_for_panel(tool_name, tool_input, decision)
    rescue StandardError => e
      # A call the guard cannot evaluate (a `~user` that does not exist, a
      # NUL byte, an unreadable record) is refused, never let through: a
      # guard that fails open is no guard.
      Decision.new(outcome: :violation, reason: "could not be decided (#{e.class}: #{e.message.to_s.lines.first.to_s.strip[0, 120]}); refusing it", skill: nil, paths: [])
    end

    # The guard's own configuration: the policy, the machine-local override,
    # and the hook entries that make it run. No skill may write any of
    # them, whatever its sets say, and a shell command that names one is
    # refused; otherwise a steered session could turn the guard off from
    # inside the session it is guarding. The environment variable cannot
    # be reached from a tool call (a command's environment ends with the
    # command), so it stays the maintainer's.
    # Everything under .soft-foundry/ is the guard's own too (the override,
    # the log, the runtime inventory): no skill needs to touch it.
    SELF_PROTECTED = [POLICY, ".claude/settings.json", ".claude/settings.local.json", ".codex/hooks.json"].freeze
    SELF_PROTECTED_DIR = File.dirname(LOCAL)

    def self_protected?(path)
      p = path.to_s
      SELF_PROTECTED.include?(p) || p == SELF_PROTECTED_DIR || p.start_with?("#{SELF_PROTECTED_DIR}/")
    end

    # A shell command can always be spelled so that no token names a file,
    # so the guard also watches its own configuration across every tool
    # call: `record_baseline!` (PreToolUse) keeps the contents of these
    # files; `check_after!` (PostToolUse, after a shell command) restores
    # any that changed during the call and reports it. A change made
    # between calls, in the maintainer's own shell, is simply the next
    # baseline. Without a baseline (removed during the same call), the
    # committed policy is the fallback and the override is removed.
    OWN_FILES = [POLICY, LOCAL, ".claude/settings.json", ".claude/settings.local.json", ".codex/hooks.json"].freeze
    BASELINE = ".soft-foundry/guard-baseline.yml"
    After = Data.define(:restored, :missing_baseline)

    def own_contents
      OWN_FILES.to_h do |rel|
        abs = File.join(@root, rel)
        [rel, File.file?(abs) && !File.symlink?(abs) ? File.binread(abs).force_encoding(Encoding::UTF_8).scrub : nil]
      end
    end

    # A baseline younger than this is kept rather than rewritten: a second
    # tool call that overlaps the first must not record the first call's
    # tamper as the new normal. A check consumes the baseline; one this
    # old was left by an interrupted call and is refreshed.
    BASELINE_MAX_AGE = 1800

    # `mode` is the mode in effect before the call. The post-call check
    # acts on it, not on the mode afterwards: a maintainer's off stands,
    # and a command that turns the guard off during the call is undone.
    #
    # A host that names each tool call (Claude Code's `tool_use_id`, the
    # same in the pre-call and post-call payloads) gets a baseline per call
    # under BASELINE_DIR: each post-call check reads only the baseline its
    # own pre-call wrote, so overlapping calls and an interrupted call's
    # leftover cannot stand in for one another. Without an id the shared
    # BASELINE is used, with the thirty-minute rule below.
    BASELINE_DIR = ".soft-foundry/guard-baselines"
    CALL_ID = /\A[A-Za-z0-9_-]{1,128}\z/

    def baseline_path(call_id)
      id = call_id.to_s
      id.match?(CALL_ID) ? File.join(@root, BASELINE_DIR, "#{id}.yml") : File.join(@root, BASELINE)
    end

    def record_baseline!(mode: nil, call_id: nil, now: Time.now)
      path = baseline_path(call_id)
      if path == File.join(@root, BASELINE) && File.file?(path) && !File.symlink?(path) && now - File.mtime(path) < BASELINE_MAX_AGE
        # A young shared baseline is kept, so an overlapping call cannot
        # record another's tamper as normal; unless it says off while the
        # guard is now on: a command can only turn the guard off, so that
        # change was the maintainer's, and keeping it would let the next
        # command switch the guard off unrestored.
        kept = (YAML.safe_load(SoftFoundry.read_text(path)) || {})["mode"] rescue nil
        return false unless kept == "off" && mode != "off"
      end
      prune_call_baselines!(now: now)
      files = own_contents
      if path != File.join(@root, BASELINE) && (outstanding = oldest_call_baseline(except: path))
        # Another call's baseline is outstanding, so that call may be
        # mid-change: the state before it is the state before this call
        # too. Its off is not inherited once the guard is on again (only
        # the maintainer turns the guard on).
        unless outstanding["mode"] == "off" && mode != "off"
          files = outstanding["files"] if outstanding["files"].is_a?(Hash)
          mode = outstanding["mode"]
        end
      end
      FileUtils.mkdir_p(File.dirname(path))
      File.delete(path) if File.symlink?(path)
      File.write(path, YAML.dump({ "version" => 1, "mode" => mode, "files" => files }.compact))
      true
    rescue SystemCallError
      false
    end

    # The oldest per-call baseline other than `except`, parsed, or nil.
    def oldest_call_baseline(except:)
      dir = File.join(@root, BASELINE_DIR)
      return nil unless File.directory?(dir) && !File.symlink?(dir)
      files = Dir.children(dir).map { |n| File.join(dir, n) }.reject { |f| f == except || File.symlink?(f) || !File.file?(f) }
      oldest = files.min_by { |f| File.mtime(f) }
      oldest && (YAML.safe_load(SoftFoundry.read_text(oldest)) || {})
    rescue Psych::Exception, SystemCallError
      nil
    end

    # A per-call baseline whose post-call never ran is removed once it is
    # older than BASELINE_MAX_AGE.
    def prune_call_baselines!(now: Time.now)
      dir = File.join(@root, BASELINE_DIR)
      return unless File.directory?(dir) && !File.symlink?(dir)
      Dir.children(dir).each do |name|
        file = File.join(dir, name)
        File.delete(file) if File.symlink?(file) || (File.file?(file) && now - File.mtime(file) >= BASELINE_MAX_AGE)
      end
    end

    def check_after!(call_id: nil, now: Time.now)
      path = baseline_path(call_id)
      recorded = File.file?(path) ? (YAML.safe_load(SoftFoundry.read_text(path)) || {}) : {}
      # Off before the call: the guard acts on nothing, the restore included.
      if recorded["mode"] == "off"
        File.delete(path)
        return After.new(restored: [], missing_baseline: false)
      end
      baseline = recorded["files"]
      missing = !baseline.is_a?(Hash)
      if missing
        committed = @git.repository? ? @git.blob("HEAD", POLICY) : nil
        baseline = { POLICY => committed, LOCAL => nil }
      end
      restored = []
      current = own_contents
      baseline.each do |rel, expected|
        next unless OWN_FILES.include?(rel)
        next if current[rel] == expected
        next if missing && rel == POLICY && expected.nil? # nothing committed to restore from
        abs = File.join(@root, rel)
        # Never write through a link: a settings file replaced by a link to
        # something else is removed as a link and restored as a file.
        File.delete(abs) if File.symlink?(abs)
        if expected.nil?
          File.delete(abs) if File.exist?(abs)
        else
          FileUtils.mkdir_p(File.dirname(abs))
          File.write(abs, expected)
        end
        restored << rel
      end
      File.delete(path) if File.file?(path) || File.symlink?(path)
      unless restored.empty?
        log_line("#{now.utc.iso8601} tamper restored=#{restored.join(',')}#{missing ? ' (no baseline; committed policy used)' : ''}")
      end
      After.new(restored: restored, missing_baseline: missing)
    end

    def decide_by_skill(tool_name, tool_input)
      record, skill, why = active
      return Decision.new(outcome: :violation, reason: @marker_problem, skill: nil, paths: []) if @marker_problem
      return Decision.new(outcome: :allow, reason: why, skill: nil, paths: []) unless skill

      sets = permission_sets(skill, record.slug)
      case tool_name
      when *WRITE_TOOLS, *PATCH_TOOLS
        # Claude Code names the file; Codex sends an apply_patch (under
        # its own name or the Edit/Write aliases) whose paths are inside
        # the patch text carried in `command`.
        paths = if tool_input["file_path"] || tool_input["notebook_path"]
                  [relative(tool_input["file_path"] || tool_input["notebook_path"])]
                else
                  patch_paths(command_text(tool_input["command"])).map { |p| relative(p) }
                end.compact
        return Decision.new(outcome: :allow, reason: "no file path in the tool call", skill: skill.name, paths: []) if paths.empty?
        outside = paths.select { |p| p.start_with?("..") || p.start_with?("/") }
        return violation(skill, outside, "outside the repository; no skill may write there") unless outside.empty?
        own = paths.select { |p| self_protected?(p) }
        return violation(skill, own, "is the guard's own configuration; no skill may write it") unless own.empty?
        denied = paths.select { |p| ControlPlane.match_any?(p, sets[:deny_write]) }
        return violation(skill, denied, "is in #{skill.name}'s deny_write set") unless denied.empty?
        unlisted = paths.reject { |p| ControlPlane.match_any?(p, sets[:write]) }
        return violation(skill, unlisted, "is not in #{skill.name}'s write set") unless unlisted.empty?
        Decision.new(outcome: :allow, reason: "in #{skill.name}'s write set", skill: skill.name, paths: paths)
      when *READ_TOOLS
        path = relative(tool_input["file_path"] || tool_input["target_file"])
        return Decision.new(outcome: :allow, reason: "no file path in the tool call", skill: skill.name, paths: []) unless path
        return violation(skill, [path], "is in #{skill.name}'s deny_read set") if ControlPlane.match_any?(path, sets[:deny_read])
        Decision.new(outcome: :allow, reason: "not denied to #{skill.name}", skill: skill.name, paths: [path])
      when *SEARCH_TOOLS
        # Grep and Glob read whatever is under their path (the pattern's
        # static prefix for Glob); a search rooted inside a deny_read path
        # is refused. A search from the root or any wider directory is
        # the documented limit of a guard that cannot filter results.
        named = [tool_input["path"]].compact.map(&:to_s)
        pattern = tool_input["pattern"].to_s
        if tool_name == "Glob" && !pattern.empty?
          static = pattern.split("/").take_while { |part| !part.match?(GLOB) }.join("/")
          named << (tool_input["path"] ? File.join(tool_input["path"].to_s, static) : static) unless static.empty?
        end
        paths = named.filter_map { |p| relative(p) }
        denied = paths.select { |p| ControlPlane.match_any?(p, sets[:deny_read]) }
        return violation(skill, denied, "searches inside #{skill.name}'s deny_read set") unless denied.empty?
        Decision.new(outcome: :allow, reason: "searches nothing denied to #{skill.name}", skill: skill.name, paths: paths)
      when *SHELL_TOOLS
        # A shell command may name what the skill may read (it runs tests,
        # the tool, and git over them), never what it may not read, and
        # never protected policy or harness material or the guard's own
        # configuration, whatever its read set says. The guard cannot know
        # what a command writes; a write to a readable deny_write path is
        # visible to the gate's staleness check and to review.
        touched = shell_paths(command_text(tool_input["command"]))
        own = touched.select { |p| self_protected?(p) }
        return violation(skill, own, "names the guard's own configuration; no skill may touch it from the shell") unless own.empty?
        guarded = touched.select { |p| ControlPlane.match_any?(p, @plane.protected_patterns) }
        return violation(skill, guarded, "names protected policy or harness material; no skill may touch it from the shell") unless guarded.empty?
        denied = touched.select do |p|
          ControlPlane.match_any?(p, sets[:deny_read]) ||
            (ControlPlane.match_any?(p, sets[:deny_write]) && !ControlPlane.match_any?(p, sets[:read]))
        end
        return violation(skill, denied, "names a path #{skill.name} may neither read nor write (a shell command may name what the skill may read)") unless denied.empty?
        Decision.new(outcome: :allow, reason: "names no path denied to #{skill.name}", skill: skill.name, paths: touched)
      else
        Decision.new(outcome: :allow, reason: "tool #{tool_name} is not guarded", skill: skill.name, paths: [])
      end
    end

    # Appends a non-allow decision to the machine-local log. Never raises:
    # a guard that cannot log must still answer.
    def log(decision, mode:, tool_name:, now: Time.now)
      log_line("#{now.utc.iso8601} #{mode} #{tool_name} skill=#{decision.skill} paths=#{decision.paths.join(',')} #{decision.reason}")
    end

    def log_line(line)
      path = File.join(@root, LOG)
      FileUtils.mkdir_p(File.dirname(path))
      File.open(path, "a") { |f| f.puts line }
    rescue SystemCallError
      nil
    end

    private

    # The panel member and stage `phase run --panel` set for this session,
    # or nil. A member name the runner does not make is ignored, not trusted.
    def panel_context
      member = @env[Panel::MEMBER_ENV].to_s
      stage = @env[Panel::STAGE_ENV].to_s
      return nil unless member.match?(Panel::NAME) && Panel::STAGES.include?(stage)
      record, = active
      phase = record && (@env.key?(MARKER_ENV) ? marked_phase : @plane.phase(record.metadata["current_phase"].to_s))
      return nil unless phase
      phase_dir = "changes/#{record.slug}/#{phase.output}/"
      draft = @env[Panel::DRAFT_ENV].to_s
      { member: member, stage: stage, skill: record && active[1]&.name, phase_dir: phase_dir, base: "#{phase_dir}panel/",
        own: "#{phase_dir}panel/#{member}/", argument: "#{phase_dir}panel/ARGUMENT.md",
        draft: draft.empty? ? nil : File.expand_path(draft) }
    end

    # In the independent stage a member writes its draft outside the
    # repository, in the folder the runner named; that write is allowed
    # here, before the skill's rule that nothing outside the repository
    # may be written.
    def own_draft_write(tool_name, tool_input)
      return nil unless WRITE_TOOLS.include?(tool_name)
      ctx = panel_context
      return nil unless ctx && ctx[:stage] == "independent" && ctx[:draft]
      path = tool_input["file_path"].to_s
      return nil if path.empty?
      abs = File.expand_path(path, @root)
      return nil unless abs.start_with?("#{ctx[:draft]}/")
      Decision.new(outcome: :allow, reason: "panel member #{ctx[:member]}'s own draft folder", skill: ctx[:skill], paths: [abs])
    end

    # Independent stage: write only the member's own draft, and name no
    # other member's draft, ARGUMENT.md, or the phase's own files, with any
    # tool. Argument stage: write only ARGUMENT.md, and touch nothing else
    # in the phase folder from the shell. Consensus stage: the drafts and
    # the argument are frozen. Narrowing never widens a skill decision.
    def narrow_for_panel(tool_name, tool_input, decision)
      ctx = panel_context
      return decision unless ctx
      member, stage = ctx.values_at(:member, :stage)
      writes = WRITE_TOOLS.include?(tool_name) || PATCH_TOOLS.include?(tool_name)
      shell = SHELL_TOOLS.include?(tool_name)
      named = (decision.paths + mentioned_paths(tool_input)).uniq
      foreign_draft = ->(p) { p.start_with?(ctx[:base]) && !p.start_with?(ctx[:own]) }
      staged_elsewhere = ->(p) { p.include?(Panel::STAGING_PREFIX) && !(ctx[:draft] && File.expand_path(p, @root).start_with?("#{ctx[:draft]}/")) }
      bad, why =
        case stage
        when "independent"
          if writes
            [decision.paths, "panel member #{member} may write only its own draft folder outside the repository in the independent stage"]
          elsif shell
            [named.select { |p| p.start_with?(ctx[:phase_dir]) || staged_elsewhere.call(p) }, "panel member #{member} may not touch the phase's files from the shell in the independent stage"]
          else
            [named.select { |p| foreign_draft.call(p) || staged_elsewhere.call(p) || (p.start_with?(ctx[:phase_dir]) && !p.start_with?(ctx[:base]) && !READ_TOOLS.include?(tool_name)) },
             "panel member #{member} may not read another member's draft or ARGUMENT.md in the independent stage"]
          end
        when "argument"
          if writes
            [decision.paths.reject { |p| p == ctx[:argument] }, "panel member #{member} may write only #{ctx[:argument]} in the argument stage"]
          elsif shell
            [named.select { |p| p.start_with?(ctx[:phase_dir]) && p != ctx[:argument] }, "panel member #{member} may touch only #{ctx[:argument]} from the shell in the argument stage; read drafts with the read tool"]
          else
            [[], nil]
          end
        else
          if writes
            [decision.paths.select { |p| p.start_with?(ctx[:base]) }, "the drafts and ARGUMENT.md are frozen in the consensus stage"]
          elsif shell
            [named.select { |p| p.start_with?(ctx[:base]) }, "the drafts and ARGUMENT.md are frozen in the consensus stage; read them with the read tool"]
          else
            [[], nil]
          end
        end
      return decision if bad.empty?
      Decision.new(outcome: :violation, reason: why, skill: decision.skill, paths: bad)
    end

    # Repository-relative forms of every string in a tool's input that names
    # a path (a path, a glob, a search root), for tools the guard does not
    # otherwise know. Absolute paths outside the repository are kept as is.
    def mentioned_paths(tool_input)
      strings = []
      walk = ->(v) { v.is_a?(Hash) ? v.each_value { |x| walk.call(x) } : v.is_a?(Array) ? v.each { |x| walk.call(x) } : (strings << v if v.is_a?(String)) }
      walk.call(tool_input)
      strings.filter_map do |text|
        next if text.include?("\n") || text.length > 4096
        next unless text.include?("/")
        candidate = text.strip
        rel = relative(candidate)
        rel = "#{rel}/" if rel && File.directory?(File.join(@root, rel.to_s)) && !rel.end_with?("/")
        rel
      end
    end

    def violation(skill, paths, reason)
      Decision.new(outcome: :violation, reason: reason, skill: skill.name, paths: paths)
    end

    def permission_sets(skill, slug)
      %w[read write deny_read deny_write].to_h do |key|
        [key.to_sym, Array(skill.permissions[key]).flat_map { |p| @plane.expand(p, change: slug) }]
      end
    end

    # A path from the tool call, repository-relative, with symlinks
    # resolved: a link in a skill's write set that points at the policy
    # is the policy. The deepest existing ancestor is resolved with
    # realpath and the rest appended, so a path that does not exist yet
    # still resolves through a linked directory. Paths outside the
    # repository keep a leading ".." or "/" so the caller can see it.
    def relative(path, base: @root)
      return nil if path.nil? || path.to_s.strip.empty?
      abs = resolve_links(File.expand_path(path.to_s, base))
      root = real_root
      return "" if abs == root
      return abs unless abs.start_with?("#{root}/")
      abs.delete_prefix("#{root}/")
    end

    def real_root
      @real_root ||= begin
        File.realpath(@root)
      rescue SystemCallError
        @root
      end
    end

    def resolve_links(abs)
      existing = abs
      rest = []
      until File.exist?(existing) || File.symlink?(existing) || existing == "/" || existing.empty?
        rest.unshift(File.basename(existing))
        existing = File.dirname(existing)
      end
      real = File.realpath(existing)
      rest.empty? ? real : File.join(real, *rest)
    rescue SystemCallError
      abs
    end

    # A command as text. Codex may send `command` as an array of
    # arguments (["apply_patch", "<patch>"] or ["rm", "-rf", "x"]).
    def command_text(command)
      command.is_a?(Array) ? command.map(&:to_s).join(" ") : command.to_s
    end

    # Every path an apply_patch touches: added, updated, deleted, and the
    # target of a move. An empty result means the text is not a patch.
    def patch_paths(text)
      text.each_line.filter_map { |line| line.strip[PATCH_HEADER, 1] }.uniq
    end

    # Tokens of a shell command that name something in the repository:
    # existing files or directories, or path-shaped tokens (containing a
    # slash or starting with a dot) under the root. The command is read
    # segment by segment (`&&`, `||`, `;`, `|`, newlines) so that a `cd`
    # moves where later tokens resolve, and once inside a directory every
    # bare token is a candidate path (a file about to be created has no
    # slash). A glob is expanded against the tree. Redirections and quotes
    # are stripped. Still a heuristic (a variable or a command
    # substitution can hide a name), which is why Bash is checked against
    # deny sets only and the gate's staleness check backs it.
    GLOB = /[*?\[{]/.freeze

    def shell_paths(command)
      cwd = "" # repository-relative directory the command is in; nil once it has left the root
      found = []
      command.split(/\s*(?:&&|\|\||;|\||\n)\s*/).each do |segment|
        tokens = segment.split(/[\s()<>]+/).filter_map do |raw|
          token = raw.gsub(/\A["']+|["']+\z/, "").sub(/\A[<>]+/, "")
          next if token.empty? || token.start_with?("-") || token.match?(/\A[A-Za-z_][A-Za-z0-9_]*=/)
          token
        end
        next if tokens.empty?
        base = cwd && (cwd.empty? ? real_root : File.join(real_root, cwd))
        tokens.each_with_index do |token, i|
          candidate = if base.nil?
                        token.start_with?("/", "~") # outside the root only an absolute path can reach back in
                      else
                        !cwd.empty? || token.include?("/") || token.start_with?(".", "~") || File.exist?(File.join(base, token))
                      end
          next unless candidate
          names = token.match?(GLOB) ? Dir.glob(token, File::FNM_DOTMATCH | File::FNM_EXTGLOB, base: base || real_root).reject { |g| %w[. ..].include?(File.basename(g)) } : []
          names = [token] if names.empty?
          names.each do |name|
            rel = relative(name, base: base || real_root)
            next if rel.nil? || rel.start_with?("/") || rel.start_with?("..")
            found << rel
          end
          # `cd DIR` (or pushd) moves the rest of the command: back to the
          # root ("" after `cd ..`), elsewhere inside it, or out of it (nil).
          next unless i.positive? && %w[cd pushd].include?(tokens[i - 1])
          target = relative(token, base: base || real_root)
          cwd = target.nil? || target.start_with?("/") || target.start_with?("..") ? nil : target
        end
      end
      found.uniq
    end
  end
end
