# frozen_string_literal: true

require "json"
require "yaml"
require_relative "text"
require_relative "onboarding"
require_relative "shell"
require_relative "git"
require_relative "control_plane"
require_relative "change_record"
require_relative "gate"
require_relative "check"
require_relative "hooks"
require_relative "errors"
require_relative "installer"
require_relative "provider"
require_relative "budget"
require_relative "billing"
require_relative "updater"
require_relative "pr_discharge"
require_relative "advisory"
require_relative "guard"
require_relative "phase_runner"
require_relative "phase_seal"
require_relative "learning"
require_relative "content_scan"
require_relative "change_index"
require_relative "snapshot"
require_relative "change_summary"
require_relative "display"
require_relative "ui/server"
require_relative "processes"
require_relative "session_ledger"
require_relative "panel"
require_relative "harness_eval"
require_relative "phase_reopen"
require_relative "parallel_run"
require_relative "release"

module SoftFoundry
  class CLI
    UPSTREAM = "https://github.com/jmscholen/soft_foundry"
    EXIT_TARGET = 1
    # `gate <phase>` on a phase whose handoff is not complete: not a pass
    # (0) and not a failing check (2).
    EXIT_NOT_COMPLETE = 3
    EXIT_CONFLICTS = 3
    EXIT_INTERNAL = 4

    def initialize(argv, out: $stdout, err: $stderr, input: $stdin, root: Dir.pwd, source: nil, updater: nil, pr_discharge: nil, shell: nil, runner: nil, ui_server: nil, processes: nil, panel_launcher: nil)
      @argv = argv.dup
      @original_argv = argv.dup
      @out = out
      @err = err
      @input = input
      @root = File.expand_path(root)
      @source = source
      @updater = updater
      @pr_discharge = pr_discharge
      @shell = shell
      @panel_launcher = panel_launcher
      @runner = runner
      @ui_server = ui_server
      @processes = processes
    end

    def run
      command = @argv.shift
      return session_log if command == "session"

      case command
      when "init" then init
      when "onboard" then onboard
      when "models" then models
      when "doctor" then doctor
      when "check" then check
      when "change" then change
      when "budget" then budget
      when "gate" then gate
      when "ci" then ci
      when "eval" then eval_command
      when "hooks" then hooks
      when "guard" then guard
      when "phase" then phase
      when "learn" then learn
      when "scan" then scan
      when "update" then update
      when "ui" then ui
      when "ps" then ps
      when "sessions" then sessions
      when "resume" then resume
      when "shell"
        shell_name = @argv.shift or raise ArgumentError, "Usage: soft-foundry shell <claude|codex|grok> [args...]"
        # The shell is where model spend actually happens, so say how it is
        # paid for before handing the terminal over.
        billing_notice(shell: shell_name) if Shell::COMMANDS.key?(shell_name)
        # Shell.launch exec()s, which discards anything still sitting in a
        # buffered stdout, so the notice has to be pushed out first.
        @out.flush
        @err.flush
        (@shell || Shell.method(:launch)).call(shell_name, @argv)
        0
      when "version", "--version", "-v"
        @out.puts SoftFoundry::VERSION
        0
      else
        help
        command.nil? ? 0 : 1
      end
    rescue InternalError => e
      @err.puts upstream_guidance(e)
      EXIT_INTERNAL
    rescue StandardError => e
      @err.puts "soft-foundry: #{e.message}"
      EXIT_TARGET
    end

    private

    def flag(name) = !!@argv.delete(name)

    MATURITY_MODES = %w[scan deep off].freeze

    def onboard
      maturity = option("--maturity") || "scan"
      reassess = flag("--reassess")
      raise TargetError, "unknown --maturity mode '#{maturity}' (expected #{MATURITY_MODES.join(', ')})" unless MATURITY_MODES.include?(maturity)
      raise TargetError, "unknown option(s): #{@argv.join(' ')}" unless @argv.empty?
      billing_notice(shell: maturity == "deep" ? "claude" : nil)
      Onboarding.new(@root, out: @out, source: @source).run(maturity:, reassess:) && 0
    end

    def init
      dry_run = flag("--dry-run")
      force = flag("--force")
      no_onboard = flag("--no-onboard")
      allow_non_git = flag("--allow-non-git")
      root_given = option("--root")
      maturity = option("--maturity") || "scan"
      reassess = flag("--reassess")
      raise TargetError, "unknown --maturity mode '#{maturity}' (expected #{MATURITY_MODES.join(', ')})" unless MATURITY_MODES.include?(maturity)
      raise TargetError, "unknown option(s): #{@argv.join(' ')}" unless @argv.empty?

      root = resolve_root(root_given, allow_non_git)
      @resolved_root = root
      installer = Installer.new(root, source: @source || Installer::Source.packaged, force: force, allow_non_git: allow_non_git)
      plan = installer.plan
      @out.puts "root: #{root}"
      @out.puts "mode: dry run, nothing written" if dry_run
      plan.actions.each { |a| @out.puts format("%-9s %s%s", a.status, a.path, a.reason.empty? ? "" : "  (#{a.reason})") }
      plan.warnings.each { |w| @out.puts "warning: #{w}" }

      unless dry_run
        installer.apply(plan)
        @applied = true
        errors = begin
          Check.new(ControlPlane.new(root)).run.select { |f| f.level == :error }
        rescue StandardError => e
          [Check::Finding.new(:error, "control plane unreadable: #{e.message}")]
        end
        if errors.empty?
          @out.puts "check: ok"
        elsif plan.clean
          raise InternalError.new("control-plane check failed immediately after a clean install", component: "control plane", diagnostic: errors.map(&:message))
        else
          @out.puts "check: failed, resolve the conflicts above and rerun"
          errors.each { |f| @out.puts "  #{f.message}" }
        end
        # Maturity assessment is independent of --no-onboard: --no-onboard
        # only opts out of provider discovery (a network operation), and
        # scan mode is offline. --maturity=off is the way to skip it.
        onboarding = Onboarding.new(root, out: @out)
        billing_notice(shell: maturity == "deep" ? "claude" : nil, root: root)
        onboarding.assess_maturity(mode: maturity, reassess:) unless maturity == "off"
        onboarding.run(providers_only: true, maturity: "off") unless no_onboard
      end

      @out.puts "summary: #{plan.counts.map { |k, v| "#{k} #{v}" }.join(', ')}"
      if plan.conflicts.positive?
        @out.puts "conflicts: #{plan.actions.select { |a| a.status == 'conflict' }.map(&:path).join(', ')}"
        @out.puts "next: compare with `git diff`, keep your version, or commit it and rerun with --force to take the canonical version (uncommitted edits are never overwritten)"
        return EXIT_CONFLICTS
      end
      0
    rescue Error
      raise
    rescue StandardError => e
      raise InternalError.new("#{e.class}: #{e.message}", component: "installer", diagnostic: Array(e.backtrace).first(5))
    end

    def resolve_root(given, allow_non_git)
      candidate = File.expand_path(given || @root)
      raise TargetError, "#{candidate} is not a directory" unless File.directory?(candidate)
      raise TargetError, "refusing to install into the filesystem root" if candidate == "/"
      return candidate if allow_non_git

      top = Git.new(candidate).toplevel
      raise TargetError, "#{candidate} is not inside a Git work tree; pass --allow-non-git to install anyway" unless top
      if given && File.realpath(candidate) != File.realpath(top)
        raise TargetError, "--root must be the repository top-level (#{top})"
      end
      top
    end

    def upstream_guidance(error)
      url = (Gem.loaded_specs["soft_foundry"]&.metadata || {}).fetch("source_code_uri", UPSTREAM)
      lines = ["soft-foundry: internal failure in #{error.component}: #{sanitize(error.message)}",
               "This is a defect in Soft Foundry #{SoftFoundry::VERSION}, not in your repository. " +
               (@applied ? "Files reported above were written before the failure; review them with `git status`." : "Nothing was changed.")]
      unless error.diagnostic.empty?
        lines << "diagnostic:"
        error.diagnostic.each { |d| lines << "  #{sanitize(d)}" }
      end
      lines << "Help fix it upstream: fork #{url}, reproduce with the diagnostic above, and open a pull request or issue."
      lines << "  gh repo fork #{url.delete_prefix('https://github.com/')} --clone"
      lines.join("\n")
    end

    # Diagnostics stay repository-relative and free of home or gem paths.
    def sanitize(text)
      gem_root = File.expand_path("../..", __dir__)
      out = text.to_s.gsub(gem_root, "<soft-foundry>")
      [@resolved_root, @root].compact.uniq.each { |r| out = out.gsub(r, ".") }
      home = begin
        Dir.home
      rescue StandardError
        nil
      end
      out = out.gsub(home, "~") if home && !home.empty? && home != "/"
      out.gsub(/[^ -~]/, "?")
    end

    def plane = @plane ||= ControlPlane.new(@root)
    def git = @git ||= Git.new(@root)

    # A single-valued option, as `--name VALUE` or `--name=VALUE`; given
    # twice it is refused rather than one spelling silently winning.
    def option(name)
      value = take_option(name)
      raise TargetError, "#{name} given twice; give it once" if value && option_present?(name)
      value
    end

    # Every occurrence of a repeatable option, e.g. multiple --confirm ID.
    def options(name)
      values = []
      values << take_option(name) while option_present?(name)
      values
    end

    def option_present?(name) = @argv.any? { |a| a == name || a.start_with?("#{name}=") }

    def take_option(name)
      index = @argv.index { |a| a == name || a.start_with?("#{name}=") }
      return nil unless index
      arg = @argv.delete_at(index)
      return arg.delete_prefix("#{name}=") unless arg == name
      @argv.delete_at(index) or raise TargetError, "#{name} requires a value"
    end

    def models
      path = File.join(@root, ".soft-foundry", "runtime.yml")
      raise "No local runtime inventory. Run `soft-foundry onboard` first." unless File.exist?(path)
      data = YAML.safe_load_file(path)
      data.fetch("providers", {}).each do |name, provider|
        @out.puts "#{name}:"
        if provider["configured"]
          Array(provider["models"]).each { |model| @out.puts "  - #{Provider.sanitize(model)}" }
          @out.puts "  ! #{Provider.sanitize(provider['error'])}" if provider["error"]
        else
          @out.puts "  (not configured)"
        end
      end
      0
    end

    def doctor
      checks = {
        "git repository" => git.repository?,
        "AGENTS.md" => File.exist?(File.join(@root, "AGENTS.md")),
        ".ai/README.md" => File.exist?(File.join(@root, ".ai/README.md")),
        ".ai/workflow.yml" => File.exist?(File.join(@root, ".ai/workflow.yml")),
        ".ai/paths.yml" => File.exist?(File.join(@root, ".ai/paths.yml")),
        "control plane check" => plane.present? && Check.new(plane).run.none? { |f| f.level == :error },
        ".ai/manifest.yml" => File.exist?(File.join(@root, Manifest::PATH)),
        "pre-commit hook" => File.exist?(File.join(@root, ".git/hooks/pre-commit")) && SoftFoundry.read_text(File.join(@root, ".git/hooks/pre-commit")).include?(Hooks::MARKER),
        "guard hook" => !Hooks.claude_installed?(@root).nil? || !Hooks.codex_installed?(@root).nil?,
        "local runtime" => File.exist?(File.join(@root, ".soft-foundry/runtime.yml"))
      }
      mode, source = Guard.mode(@root)
      hosts = "claude: #{Hooks.claude_installed?(@root) ? 'installed' : 'not installed'}, codex: #{Hooks.codex_installed?(@root) ? 'installed' : 'not installed'}"
      detail = { "guard hook" => " (#{hosts}; mode: #{mode}, #{source})#{checks['guard hook'] ? '' : '; install with `soft-foundry hooks install --claude` or `--codex`'}" }
      checks.each { |name, ok| @out.puts "#{ok ? '✓ pass' : '✗ fail'} #{name}#{detail[name]}" }
      @out.puts session_hook_line
      checks.values.all? ? 0 : 2
    end

    def check
      findings = Check.new(plane).run
      findings.each { |f| @out.puts "#{f.level == :error ? '✗ error' : '! warning'} #{f.message}" }
      errors = findings.count { |f| f.level == :error }
      @out.puts(errors.zero? ? "✓ pass control plane: #{plane.phases.size} phases, #{plane.skill_names.size} skills, no errors" : "✗ fail control plane: #{errors} error(s)")
      errors.zero? ? 0 : 2
    end

    def change
      sub = @argv.shift
      case sub
      when "new"
        slug = @argv.shift or raise ArgumentError, "Usage: soft-foundry change new <slug> [--title TITLE] [--branch BRANCH] [--track TRACK] [--scope GLOB[,GLOB...]] [--type #{ChangeRecord::TYPES.join('|')}] [--risk #{ChangeRecord::RISKS.join('|')}]"
        title = option("--title")
        type = option("--type")
        risk = option("--risk")
        scope = option("--scope")&.split(",")&.map(&:strip)
        problems = scope ? scope.flat_map { |g| Declarations.syntax_problems(g, :scope) } : []
        raise TargetError, problems.join("; ") unless problems.empty?
        branch = option("--branch") || (git.repository? ? git.branch : nil)
        track = option("--track") || plane.default_track
        unless plane.track(track)
          @err.puts "unknown track '#{track}'; .ai/workflow.yml defines: #{plane.track_names.join(', ')}"
          return EXIT_TARGET
        end
        record = ChangeRecord.create(@root, slug, control_plane: plane, title: title, branch: branch, worktree: @root, track: track, scope: scope, type: type, risk: risk)
        @out.puts "created #{relative(record.dir)} with #{plane.phases.size} phase directories"
        @out.puts "branch: #{branch || slug}"
        @out.puts "type: #{type}" if type
        @out.puts "risk: #{risk}" if risk
        @out.puts "scope: #{scope.join(', ')}" if scope&.any?
        @out.puts track_line(record)
        billing_notice(record: record)
        0
      when "status"
        json = flag("--json")
        slug = @argv.shift || current_slug
        json ? status_json(slug) : status(slug)
      when "summary"
        change_summary(@argv.first.to_s.start_with?("-") ? nil : @argv.shift)
      when "list"
        if flag("--json")
          @out.puts JSON.pretty_generate(snapshot.board)
        else
          list_changes.each { |slug| @out.puts slug }
        end
        0
      when "close"
        change_close(@argv.shift)
      when "request-discharge"
        change_request_discharge(@argv.shift)
      when "size"
        change_size(@argv.first.to_s.start_with?("-") ? nil : @argv.shift)
      when "vet"
        change_vet(@argv.shift)
      when "reopen"
        change_reopen(@argv.shift)
      when "release"
        change_release(@argv.first.to_s.start_with?("-") ? nil : @argv.shift)
      when "discharge"
        change_discharge
      else
        @err.puts "Usage: soft-foundry change <new|status|summary|list|size|vet|reopen|release|discharge|close|request-discharge>"
        1
      end
    end

    # `change summary [slug]`: where the change is now, one fact per line,
    # from the recorded files alone (no gate, no writes). The slug must be
    # one of the existing changes.
    def change_summary(slug)
      raise TargetError, "unknown option(s): #{@argv.join(' ')}" unless @argv.empty?
      slug ||= current_slug
      known = list_changes
      raise TargetError, "no change '#{Display.safe(slug)}'; known changes: #{known.empty? ? 'none' : Display.list(known, limit: 20)}" unless known.include?(slug)
      ChangeSummary.new(load_record(slug), git: git).lines.each { |line| @out.puts line }
      0
    end

    # `change size [slug] [--phase verify|evaluate|attack] [--since COMMIT]`:
    # the check size the diff calls for, one fact per line: the phase, the
    # size, the applied scope, the diff base, and a reason per triggering
    # path. Exit 0 when a size was computed; it is never guessed when git
    # cannot answer.
    def change_size(slug)
      phase = option("--phase") || "verify"
      since = option("--since")
      raise TargetError, "unknown option(s): #{@argv.join(' ')}" unless @argv.empty?
      slug ||= current_slug
      record = load_record(slug)
      raise TargetError, "#{slug}: not a git repository; the size is computed from the diff" unless git.repository?
      raise TargetError, "--since '#{since}' is not a commit in this repository; pass a commit hash" if since && !(since.match?(Gate::SHA) && git.commit?(since))
      result = Sizing.new(record, git: git).compute(phase, since: since)
      @out.puts "phase: #{result.phase}"
      @out.puts "size: #{result.size}"
      @out.puts "scope: #{result.applied}"
      @out.puts "base: #{result.base}" if result.base
      result.reasons.each { |reason| @out.puts "reason: #{reason}" }
      0
    end

    # The person's acceptance of an explored feature. Everything refused
    # here is something the person is told how to fix; the record itself
    # only changes once all of it holds.
    def change_vet(slug)
      slug or raise ArgumentError, "Usage: soft-foundry change vet <slug> [--by NAME]"
      by = option("--by") || (git.repository? && git.user_name) || ENV["USER"] || "unknown"
      raise TargetError, "unknown option(s): #{@argv.join(' ')}" unless @argv.empty?

      record = load_record(slug)
      definition = record.track_definition
      unless definition&.exploring?
        @err.puts "#{slug}: track '#{record.track}' has no exploring stage, so there is nothing to vet; the phases apply in order"
        return EXIT_TARGET
      end
      unless record.exploring?
        @err.puts "#{slug}: is not exploring (status: #{record.metadata['status']}); `change reopen` sends a vetted change back to exploring"
        return EXIT_TARGET
      end

      problems = []
      risk = record.metadata["risk"].to_s
      if risk.empty? || risk.match?(Gate::PLACEHOLDER)
        problems << "risk is not classified in metadata.yml; classify it first (a high risk change must move to the gated track)"
      elsif (forced = plane.track_forced_by_risk(risk)) && forced != record.track
        problems << "risk #{risk} forces the #{forced} track; set track: #{forced} and status: intake in metadata.yml and run the phases in order"
      end
      problems << "#{relative(record.iterations_path)} records no iteration; the exploring stage has to have happened before it can be vetted" if record.iterations.empty?
      gate = Gate.new(record, git: git)
      definition.vet_requires.each do |id|
        phase = plane.phase(id) or next problems << "track #{record.track} requires unknown phase '#{id}'"
        phase_status = record.phase_status(phase)
        if phase_status != "complete"
          problems << "#{phase.output} is #{phase_status || 'missing'}; it must be complete with no TBD before vetting"
          next
        end
        result = gate.evaluate(phase)
        problems << "#{phase.output} gate fails: #{result.checks.select { |c| c.outcome == :fail }.map { |c| "#{c.name} (#{c.detail})" }.join('; ')}" if result.failed?
        if git.repository?
          dirty = git.dirty_paths.select { |p| p.start_with?("changes/#{slug}/#{phase.output}/") }
          problems << "#{phase.output} has uncommitted changes (#{dirty.first(3).join(', ')}); commit it so the vet can lock it at a commit" unless dirty.empty?
        end
      end
      unless problems.empty?
        @err.puts "#{slug}: cannot vet"
        problems.each { |p| @err.puts "  ✗ fail #{p}" }
        return EXIT_TARGET
      end

      sha = git.repository? ? git.head_sha : nil
      record.vet!(by: by, commit: sha)
      @out.puts "#{slug}: vetted by #{by} at #{sha ? sha[0, 12] : 'no commit (not a git repository)'}"
      @out.puts "  02-specification is locked at that commit; phases from 05-implementation onward now apply as on the gated track"
      print_advisories(record)
      0
    end

    # Back to exploring: the person wants the feature reshaped, not fixed.
    def change_reopen(slug)
      slug or raise ArgumentError, "Usage: soft-foundry change reopen <slug> --reason TEXT"
      reason = option("--reason")
      raise TargetError, "unknown option(s): #{@argv.join(' ')}" unless @argv.empty?
      raise ArgumentError, "--reason is required: say why the feature is going back to exploring" if reason.to_s.strip.empty?

      record = load_record(slug)
      unless record.track_definition&.exploring?
        @err.puts "#{slug}: track '#{record.track}' has no exploring stage to reopen into"
        return EXIT_TARGET
      end
      if record.exploring?
        @out.puts "#{slug}: already exploring"
        return 0
      end
      if record.metadata["status"].to_s == "closed"
        @err.puts "#{slug}: is closed; a merged change is reshaped by a new change, not by reopening this record"
        return EXIT_TARGET
      end
      if record.released?
        @err.puts "#{slug}: is released; discharge its open items with `soft-foundry change discharge` and close it, or reshape the feature in a new change"
        return EXIT_TARGET
      end
      reset = record.reopen!(reason: reason)
      @out.puts "#{slug}: reopened for exploring (#{reason})"
      @out.puts(reset.empty? ? "  no hardening phase had started" : "  reset to pending, outputs kept: #{reset.join(', ')}")
      0
    end

    def track_line(record)
      track = Snapshot.track(record)
      return "track: #{track['name']} (not defined in .ai/workflow.yml)" unless track["defined"]
      line = "track: #{track['name']}"
      if track["exploring"]
        n = track["iterations"]
        deployed = track["last_deployed"]
        line += " (exploring; #{n} #{n == 1 ? 'iteration' : 'iterations'} recorded#{deployed ? ", last deployed to #{deployed}" : ''}; run `soft-foundry change vet` when the person has accepted the feature)"
      elsif (v = track["vetted"])
        line += " (vetted by #{v['by']} at #{v['commit'][0, 12]} on #{v['at']}; specification locked)"
      elsif track["exploring_stage"]
        line += " (exploring stage not entered)"
      end
      line
    end

    # The mechanical half (branch merged, no undischarged condition left
    # unconfirmed) of closing a change record's lifecycle. See
    # .ai/skills/final-judgment/template/evidence.yml for `undischarged`.
    def change_close(slug)
      slug or raise ArgumentError, "Usage: soft-foundry change close <slug> [--pr NUMBER] [--confirm ID]... [--force]"
      pr = option("--pr")
      confirmed = options("--confirm")
      force = flag("--force")
      raise TargetError, "unknown option(s): #{@argv.join(' ')}" unless @argv.empty?

      record = load_record(slug)
      if record.metadata["status"] == "closed"
        @out.puts "#{slug}: already closed"
        return 0
      end

      # A released record is closed once what it owes is discharged. Items
      # carried from the final judgment are the same conditions `discharge!`
      # moves, so discharging one here counts as the confirmation.
      if record.released?
        open = record.open_release_items
        if !open.empty? && !force
          @err.puts "#{slug}: cannot close: released with #{open.size} open item(s) #{open.map { |i| i['id'] }.join(', ')}; discharge each with `soft-foundry change discharge ID --note TEXT`, or pass --force to close anyway"
          return EXIT_TARGET
        end
        confirmed += record.release_items.select { |i| i["from"] == "judgment" && ChangeRecord.discharged?(i) }.map { |i| i["id"].to_s }
      end

      unless force
        if (judged = record.judgment_status) != "complete"
          @err.puts "#{slug}: cannot close: 14-judgment is #{judged || 'missing'}; a change is complete only with a final judgment (.ai/workflow.yml rules.final_judgment_required), so run the judge phase (`soft-foundry phase run judge`) or pass --force to close without one"
          return EXIT_TARGET
        end
        outcome = record.judgment_outcome
        if %w[BLOCKED REJECTED].include?(outcome)
          back = outcome == "BLOCKED" ? "remediate (`soft-foundry phase run remediate`, then verify onward)" : "intake (the request is reconsidered from the start)"
          @err.puts "#{slug}: cannot close: the final judgment is #{outcome}; a #{outcome} change returns to #{back}, it does not close; pass --force to close anyway"
          return EXIT_TARGET
        end
        branch = git.repository? ? git.default_branch : nil
        sha = record.finished_commit_sha
        if sha.nil?
          @err.puts "#{slug}: has not reached the end of its lifecycle yet (a required phase is still pending and not skipped-with-rationale), so there is nothing to confirm as merged; pass --force to close anyway"
          return EXIT_TARGET
        end
        unless branch && git.ancestor?(sha, branch)
          @err.puts "#{slug}: finished commit #{sha} is not reachable from #{branch || 'the default branch'} yet; pass --force to close anyway"
          return EXIT_TARGET
        end
      end

      undischarged = record.undischarged_acceptance
      confirmed += (@pr_discharge || PrDischarge.new(@root)).confirmed_ids(pr) if pr
      missing = undischarged.reject { |item| confirmed.include?(item["id"]) }
      unless missing.empty?
        @err.puts "#{slug}: cannot close - undischarged and unconfirmed: #{missing.map { |m| m['id'] }.join(', ')}"
        @err.puts "confirm with --confirm ID (repeatable) once a human has verified it, or --pr NUMBER if a human already replied \"CONFIRMED: <id>\" there"
        return EXIT_TARGET
      end

      unless undischarged.empty?
        by = if pr then "PR ##{pr} comment"
             elsif record.released? then "change discharge"
             else "explicit --confirm"
             end
        record.discharge!(undischarged, confirmed_by: by)
      end
      # Closing is the go-live moment, so anything still owed is said here
      # one last time; it is advice for the person shipping, not a refusal.
      print_advisories(record)
      record.close!
      @out.puts "#{slug}: closed#{undischarged.empty? ? '' : " (discharged: #{undischarged.map { |i| i['id'] }.join(', ')})"}"
      0
    end

    # `change release [slug] --item ID=DESCRIPTION...`: a finished, approved
    # change that still owes real-world confirmations. `closed` stays the
    # only end state; this records what is owed until `change close`.
    def change_release(slug)
      items = options("--item")
      raise TargetError, "unknown option(s): #{@argv.join(' ')}" unless @argv.empty?

      slug ||= current_slug
      record = load_record(slug)
      block = Release.new(@root, plane: plane, git: git, record: record).release(items)
      @out.puts "#{slug}: released"
      print_release_items(slug, record.open_release_items)
      @out.puts "released: #{slug}: recorded at #{block['at']}#{block['commit'] ? " (commit #{block['commit'][0, 12]})" : ''}"
      print_advisories(record)
      0
    end

    # `change discharge ID --note TEXT [--change SLUG]`: one open release
    # item confirmed, with the time, commit, and note.
    def change_discharge
      id = @argv.shift
      raise ArgumentError, "Usage: soft-foundry change discharge ITEM-ID --note TEXT [--change SLUG]" if id.nil? || id.start_with?("-")

      note = option("--note")
      slug = option("--change") || current_slug
      raise TargetError, "unknown option(s): #{@argv.join(' ')}" unless @argv.empty?
      raise ArgumentError, "--note is required: say how #{id} was confirmed (it is kept in the record)" if note.nil?

      record = load_record(slug)
      open = Release.new(@root, plane: plane, git: git, record: record).discharge(id, note: note)
      @out.puts "#{slug}: discharged #{id}"
      print_release_items(slug, open)
      @out.puts "released: #{slug}: every item is discharged; run `soft-foundry change close #{slug}`" if open.empty?
      0
    end

    # One line stating what a released change still owes.
    def print_release_items(slug, open)
      return @out.puts("released: #{slug}: 0 open item(s)") if open.empty?

      @out.puts "released: #{slug}: #{open.size} open item(s): #{open.map { |i| i['id'] }.join(', ')}"
    end

    def change_request_discharge(slug)
      slug or raise ArgumentError, "Usage: soft-foundry change request-discharge <slug> --pr NUMBER"
      pr = option("--pr") or raise ArgumentError, "--pr is required"
      raise TargetError, "unknown option(s): #{@argv.join(' ')}" unless @argv.empty?

      record = load_record(slug)
      items = record.undischarged_acceptance
      if items.empty?
        @out.puts "#{slug}: nothing undischarged"
        return 0
      end
      (@pr_discharge || PrDischarge.new(@root)).request(pr, items)
      @out.puts "#{slug}: posted a discharge request to PR ##{pr} for #{items.map { |i| i['id'] }.join(', ')}"
      0
    end

    def status(slug)
      record = load_record(slug)
      meta = record.metadata
      @out.puts "#{slug}: #{meta.dig('change', 'title')}  [status: #{meta['status']}, phase: #{meta['current_phase']}, risk: #{meta['risk']}]"
      @out.puts "  #{track_line(record)}"
      @out.puts "  scope: #{record.scope.join(', ')}" unless record.scope.empty?
      if record.released?
        open = record.open_release_items
        @out.puts "  released: #{slug}: #{open.size} open item(s)#{open.empty? ? '' : ": #{open.map { |i| i['id'] }.join(', ')}"}"
      end
      results = Gate.new(record, git: git).evaluate_all
      results.each do |r|
        note = summarize(r)
        note = record.skip_reason(r.phase).to_s if note.empty? && r.status.to_s == "pending"
        @out.puts format("  %-22s %-12s %s", r.phase.output, r.status, note).rstrip
      end
      print_advisories(record)
      results.any?(&:failed?) ? 2 : 0
    end

    # The same state as `status`, as JSON (Snapshot#change), with the same
    # exit code. The shape is versioned and not yet a stable contract.
    def status_json(slug)
      change = snapshot.change(slug)
      @out.puts JSON.pretty_generate(change)
      change["failed"] ? 2 : 0
    end

    def budget
      sub = @argv.shift
      case sub
      when "status" then budget_status
      when "record" then budget_record
      when "threshold" then budget_threshold
      else
        @err.puts "Usage: soft-foundry budget <status|record|threshold> [options]"
        1
      end
    end

    def budget_status
      slug = option("--change") || current_slug
      raise TargetError, "unknown option(s): #{@argv.join(' ')}" unless @argv.empty?
      record = load_record(slug)
      b = Budget.new(record)
      risk = declared_risk(record)
      policy = Budget.policy(plane, risk: risk)
      mode = Billing.detect
      t = b.totals
      @out.puts "change: #{slug}  risk: #{risk || 'unset'}"
      @out.puts "billing: #{mode.mode} (#{mode.reason})"
      @out.puts "tokens in/out: #{t.tokens_in}/#{t.tokens_out}"
      if t.estimated_usd
        @out.puts format("estimated spend: $%.2f", t.estimated_usd)
      else
        @out.puts "estimated spend: unknown (no priced entries recorded)"
      end
      @out.puts "entries missing cost: #{t.entries_missing_cost}" if t.entries_missing_cost.positive?
      if mode.subscription?
        @out.puts "budget: not applicable on a subscription; the ledger above is kept for reference only (set #{Billing::OVERRIDE_ENV}=api if usage here is actually metered)"
        return 0
      end
      @out.puts format("cap (max_usd_per_change): $%.2f", policy.max_usd_per_change) if policy.max_usd_per_change
      @out.puts format("requires human approval above: $%.2f (see .ai/policies/human-boundaries.yml)", policy.require_human_approval_above_usd) if policy.require_human_approval_above_usd
      @out.puts threshold_line(Budget.warn_threshold(@root, policy), t.estimated_usd)
      if b.over_cap?(policy)
        @out.puts "OVER CAP: this change's declared budget is a financial commitment under human-boundaries.yml; stop and get approval before continuing."
        return 2
      end
      0
    end

    def budget_record
      slug = option("--change") || current_slug
      phase = option("--phase") or raise ArgumentError, "Usage: soft-foundry budget record --phase PHASE --provider NAME --model NAME --tokens-in N --tokens-out N [--usd X] [--change SLUG]"
      provider = option("--provider") or raise ArgumentError, "--provider is required"
      model = option("--model") or raise ArgumentError, "--model is required"
      tokens_in = Integer(option("--tokens-in") || raise(ArgumentError, "--tokens-in is required"))
      tokens_out = Integer(option("--tokens-out") || raise(ArgumentError, "--tokens-out is required"))
      usd = option("--usd")
      raise TargetError, "unknown option(s): #{@argv.join(' ')}" unless @argv.empty?
      record = load_record(slug)
      b = Budget.new(record)
      before = b.totals.estimated_usd
      b.record!(phase:, provider:, model:, tokens_in:, tokens_out:, estimated_usd: usd&.to_f)
      @out.puts "recorded: #{phase} #{provider}/#{model} #{tokens_in}in/#{tokens_out}out#{usd ? format(' $%.2f', usd.to_f) : ''}"

      # The ledger is the only thing that moves, so this is the one moment a
      # periodic warning can fire: when this entry pushed the running total
      # past another interval, the approval line, or the cap.
      mode = Billing.detect
      return 0 if mode.subscription?
      after = b.totals.estimated_usd
      policy = Budget.policy(plane, risk: declared_risk(record))
      threshold = Budget.warn_threshold(@root, policy)
      crossed = threshold.enabled? ? Budget.thresholds_crossed(before, after, threshold.usd) : []
      unless crossed.empty?
        cap = policy.max_usd_per_change ? format(" of the $%.2f cap", policy.max_usd_per_change) : ""
        @out.puts format("WARNING: recorded spend for %s has passed $%.2f (now $%.2f%s); `soft-foundry budget threshold <usd|off>` adjusts how often this warns", slug, crossed.last, after, cap)
      end
      approval = policy.require_human_approval_above_usd
      if approval && after && after > approval && (before.nil? || before <= approval)
        @out.puts format("HUMAN APPROVAL REQUIRED: recorded spend $%.2f is above $%.2f; continuing is a financial commitment under .ai/policies/human-boundaries.yml", after, approval)
      end
      if b.over_cap?(policy)
        @out.puts "OVER CAP: this change's declared budget is a financial commitment under human-boundaries.yml; stop and get approval before continuing."
        return 2
      end
      0
    end

    # Show or set the machine-local warning interval. `off` silences the
    # periodic warning, `default` drops the local override so the policy's
    # value applies again.
    def budget_threshold
      value = @argv.shift
      raise TargetError, "unknown option(s): #{@argv.join(' ')}" unless @argv.empty?
      policy = Budget.policy(plane)
      unless value.nil?
        case value
        when "off" then Budget.set_warn_threshold!(@root, 0)
        when "default" then Budget.set_warn_threshold!(@root, nil)
        else
          usd = begin
            Float(value)
          rescue ArgumentError, TypeError
            raise TargetError, "expected a dollar amount, `off`, or `default`; got '#{value}'"
          end
          raise TargetError, "the warning interval must be positive; use `off` to silence warnings" unless usd.positive?
          Budget.set_warn_threshold!(@root, usd)
        end
      end
      threshold = Budget.warn_threshold(@root, policy)
      @out.puts threshold_line(threshold, nil)
      @out.puts "source: #{threshold.source}#{threshold.source == Budget::LOCAL_SETTINGS ? ' (machine-local, gitignored)' : ''}"
      0
    end

    def threshold_line(threshold, spent)
      return "periodic warnings: off (`soft-foundry budget threshold <usd>` turns them on)" unless threshold.enabled?
      nxt = Budget.next_threshold(spent, threshold.usd)
      format("warns every $%.2f of recorded spend (next warning at $%.2f)", threshold.usd, nxt)
    end

    def declared_risk(record)
      risk = record.metadata["risk"]
      risk.nil? || risk == "TBD" ? nil : risk
    end

    # How model usage is paid for here and, only when it is metered, that
    # the budget policy applies and where the current change stands. Printed
    # wherever spend is about to start or a change begins. A subscription is
    # a flat fee with nothing metered, so nothing budget-shaped applies.
    def billing_notice(shell: nil, record: nil, root: @root)
      mode = Billing.detect(shell: shell)
      plane = root == @root ? self.plane : ControlPlane.new(root)
      if mode.subscription?
        @out.puts "billing: subscription (#{mode.reason}); no budget applies"
        @out.puts "         set #{Billing::OVERRIDE_ENV}=api if usage here is actually metered"
        return mode
      end
      @out.puts "billing: API key (#{mode.reason}); the budget policy in .ai/policies/budget.yml applies"
      return mode unless plane.present?
      record ||= begin
        load_record(current_slug)
      rescue StandardError
        nil
      end
      risk = record && declared_risk(record)
      policy = Budget.policy(plane, risk: risk)
      threshold = Budget.warn_threshold(root, policy)
      cap = policy.max_usd_per_change ? format("cap $%.2f per change (risk: %s)", policy.max_usd_per_change, risk || "unset") : "no per-change cap"
      approval = policy.require_human_approval_above_usd ? format("; human approval required above $%.2f", policy.require_human_approval_above_usd) : ""
      @out.puts "budget:  #{cap}#{approval}"
      spent = record && Budget.new(record).totals.estimated_usd
      @out.puts "budget:  #{threshold_line(threshold, spent)}"
      if record
        @out.puts format("budget:  %s recorded so far: $%.2f", record.slug, spent || 0.0)
      else
        @out.puts "budget:  no change record for this branch yet; spend is tracked per change with `soft-foundry budget record`"
      end
      mode
    rescue Error
      raise
    rescue StandardError => e
      @out.puts "budget:  could not read the budget policy (#{e.message})"
      mode
    end

    def gate
      target = @argv.shift or raise ArgumentError, "Usage: soft-foundry gate <phase|all> [--change SLUG]"
      slug = option("--change") || current_slug
      record = load_record(slug)
      gate = Gate.new(record, git: git)
      results = target == "all" ? gate.evaluate_all : [gate.evaluate(target)]
      results.each { |r| print_result(r) }
      print_advisories(record)
      return 2 if results.any?(&:failed?)
      # One phase named that is pending, in progress, or blocked has nothing
      # to pass: the line says so as before, and the exit says it is not a pass.
      return EXIT_NOT_COMPLETE if target != "all" && results.first.status != "complete"
      0
    end

    # `eval [--live] [--shell S] [--case ID]... [--json] [-- shell args]`:
    # the harness evals under .ai/harness-evals/cases/. One status line per
    # case, then a summary; exit 0 only when every run case passed. Live
    # cases are skipped unless --live names a shell.
    def eval_command
      live = flag("--live")
      json = flag("--json")
      shell = option("--shell")
      ids = options("--case")
      extra = []
      if (i = @argv.index("--"))
        extra = @argv[(i + 1)..]
        @argv = @argv[0...i]
      end
      raise TargetError, "unknown option(s): #{@argv.join(' ')}" unless @argv.empty?
      if shell && !PhaseRunner::SHELLS.key?(shell)
        raise TargetError, "--shell takes one of #{PhaseRunner::SHELLS.keys.join(', ')}; got '#{shell}'"
      end
      results = HarnessEval::Runner.new(@root, plane: plane).run(ids: ids, live: live, shell: shell, extra: extra, shell_runner: @runner) do |r|
        @out.puts eval_line(r) unless json
        @out.flush
      end
      counts = eval_counts(results)
      if json
        @out.puts JSON.pretty_generate("version" => 1, "stable" => false, "results" => results.map(&:to_h), "summary" => counts)
      else
        @out.puts eval_summary(counts)
      end
      counts["failed"].zero? && counts["errors"].zero? ? 0 : 2
    end

    def eval_line(result)
      mark = { "pass" => "✓ pass", "fail" => "✗ fail", "error" => "✗ error", "skip" => "- skip" }.fetch(result.outcome)
      "#{mark} eval #{result.id}: #{result.detail}"
    end

    def eval_counts(results)
      { "passed" => results.count { |r| r.outcome == "pass" }, "failed" => results.count { |r| r.outcome == "fail" },
        "errors" => results.count { |r| r.outcome == "error" }, "skipped" => results.count { |r| r.outcome == "skip" } }
    end

    def eval_summary(counts)
      ok = counts["failed"].zero? && counts["errors"].zero?
      "#{ok ? '✓ pass' : '✗ fail'} eval: #{counts['passed']} passed, #{counts['failed']} failed, #{counts['errors']} #{counts['errors'] == 1 ? 'error' : 'errors'}, #{counts['skipped']} skipped"
    end

    def ci
      code = check
      # The deterministic harness evals: does this control plane's gate
      # still refuse the defects the cases plant? Live cases need a shell
      # and are not run here.
      results = HarnessEval::Runner.new(@root, plane: plane).run(live: false) do |r|
        @out.puts eval_line(r) unless r.outcome == "skip"
      end
      counts = eval_counts(results)
      unless results.empty?
        @out.puts eval_summary(counts)
        code = 2 unless counts["failed"].zero? && counts["errors"].zero?
      end
      list_changes.each do |slug|
        record = load_record(slug)
        if record.metadata["status"] == "closed"
          @out.puts "\nchange #{slug} (closed, skipped)"
          next
        end
        if record.released?
          # Finished and approved, still owing confirmations: commit-bound
          # evidence is not re-gated (as for closed), and what is owed is listed.
          @out.puts "\nchange #{slug} (released, not re-gated)"
          open = record.open_release_items
          if open.empty?
            if index.merged_unclosed?(record)
              @out.puts "  ✗ fail released: #{slug}: no open items remain and it is merged into #{index.default_branch}, but status is still 'released' - run `soft-foundry change close #{slug}`"
              code = 2
            else
              @out.puts "  released: #{slug}: no open items remain; run `soft-foundry change close #{slug}` once it is merged"
            end
          else
            @out.puts "  released: #{slug}: #{open.size} open item(s): #{open.map { |i| i['id'] }.join(', ')}"
            @out.puts "advisory: #{slug} is released with #{open.size} open item(s) to discharge before it is closed (informational, does not block the gate)"
            open.each { |i| @out.puts "  ! warn owed #{i['id']}: #{i['description']}" }
          end
          next
        end
        @out.puts "\nchange #{slug}"
        results = Gate.new(record, git: git).evaluate_all
        results.reject(&:skipped?).each { |r| print_result(r) }
        code = 2 if results.any?(&:failed?)
        print_advisories(record)
        if index.merged_unclosed?(record)
          @out.puts "  ✗ fail merged into #{index.default_branch} but status is '#{record.metadata['status']}', not 'closed' — run `soft-foundry change close #{slug}`"
          code = 2
        end
      end
      @out.puts(code.zero? ? "\n✓ ci passed" : "\n✗ ci failed")
      code
    end

    def hooks
      sub = @argv.shift
      claude = flag("--claude")
      codex = flag("--codex")
      local = flag("--local")
      user_sessions = flag("--sessions")
      raise TargetError, "unknown option(s): #{@argv.join(' ')}" unless @argv.empty?
      raise TargetError, "--local applies to --claude only; Codex reads project hooks from .codex/hooks.json" if local && codex
      case sub
      when "install"
        install_sessions if user_sessions
        if claude || codex
          mode, source = Guard.mode(@root)
          if claude
            path = Hooks.install_claude(@root, local: local)
            @out.puts "installed guard hook in #{relative(path)} (PreToolUse: #{Hooks::GUARD_MATCHER})"
            @out.puts "installed post-call check in #{relative(path)} (PostToolUse: #{Hooks::GUARD_AFTER_MATCHER}; restores the guard's own configuration if a command changed it)"
          end
          if codex
            path = Hooks.install_codex(@root)
            @out.puts "installed guard hook in #{relative(path)} (PreToolUse: #{Hooks::CODEX_GUARD_MATCHER})"
            @out.puts "codex runs a project hook only after you review and trust it: open codex in this repository and run /hooks"
          end
          @out.puts "guard mode: #{mode} (#{source})"
        elsif !user_sessions
          @out.puts "installed #{relative(Hooks.install(@root))}"
        end
        0
      when "uninstall"
        raise ArgumentError, "Usage: soft-foundry hooks uninstall --claude [--local] | --codex | --sessions" unless claude || codex || user_sessions
        uninstall_sessions if user_sessions
        if claude
          path = Hooks.uninstall_claude(@root, local: local)
          @out.puts(path ? "removed guard hook from #{relative(path)}" : "no guard hook installed in #{relative(Hooks.claude_settings_path(@root, local: local))}")
        end
        if codex
          path = Hooks.uninstall_codex(@root)
          @out.puts(path ? "removed guard hook from #{relative(path)}" : "no guard hook installed in #{relative(Hooks.codex_hooks_path(@root))}")
        end
        0
      else
        raise ArgumentError, "Usage: soft-foundry hooks install [--claude [--local]] [--codex] [--sessions] | hooks uninstall --claude [--local] | --codex | --sessions"
      end
    end

    # `scan [paths...]`: the content scan over the control plane and every
    # change record (or the given paths), on demand. Exit 2 on errors.
    def scan
      paths = @argv.dup
      @argv = []
      if paths.empty?
        paths = ContentScan.control_plane_paths(@root)
        list_changes.each { |slug| paths += ContentScan.record_paths(@root, slug) }
      else
        paths = paths.flat_map do |p|
          rel = File.expand_path(p, @root).delete_prefix("#{@root}/")
          File.directory?(File.join(@root, rel)) ? Dir.glob("#{rel}/**/*", File::FNM_DOTMATCH, base: @root).select { |r| File.file?(File.join(@root, r)) } : [rel]
        end
      end
      findings = ContentScan.scan_paths(@root, paths)
      findings.each { |f| @out.puts "#{f.level == :error ? '✗ error' : '! warning'} #{f.path}:#{f.line} #{f.kind}: #{f.detail}" }
      errors = findings.count { |f| f.level == :error }
      warnings = findings.size - errors
      if findings.empty?
        @out.puts "✓ pass scan: #{paths.size} files, no findings"
        0
      else
        @out.puts "#{errors.zero? ? '! warn' : '✗ fail'} scan: #{errors} #{errors == 1 ? 'error' : 'errors'}, #{warnings} #{warnings == 1 ? 'warning' : 'warnings'} in #{paths.size} files"
        errors.zero? ? 0 : 2
      end
    end

    # `learn list` shows instincts across every record; `learn promote`
    # copies those above the threshold into .ai/rules/learned.md through
    # the change record on the current branch.
    def learn
      sub = @argv.shift
      min = option("--min-confidence")
      dry_run = flag("--dry-run")
      raise TargetError, "unknown option(s): #{@argv.join(' ')}" unless @argv.empty?
      threshold = min ? Float(min) : Learning.min_confidence(@root)
      case sub
      when "list"
        instincts = Learning.all(@root, plane).select { |i| i.confidence >= (min ? threshold : 0.0) }
        if instincts.empty?
          @out.puts "no instincts recorded#{min ? " at or above #{format('%.2f', threshold)}" : ''}; the learning phase writes them to 15-learning/instincts.yml"
        else
          instincts.each { |i| @out.puts format("%.2f %s %s (%s; %s)", i.confidence, i.change, i.id, i.trigger, i.action) }
        end
        0
      when "promote"
        slug = begin
          current_slug
        rescue RuntimeError => e
          @err.puts "✗ fail learn promote: #{e.message}; a promotion is a change to .ai/rules and goes through a change record"
          return EXIT_TARGET
        end
        record = load_record(slug)
        if record.finished?
          @err.puts "✗ fail learn promote: change #{slug} is #{record.metadata['status']}; open a new change for the promotion"
          return EXIT_TARGET
        end
        already = Learning.promoted_ids(@root)
        chosen = []
        Learning.all(@root, plane).each do |i|
          if already.include?(i.id) || chosen.any? { |c| c.id == i.id }
            @out.puts "- skip #{i.id}: already in #{Learning::RULES}"
          elsif i.confidence < threshold
            @out.puts "- skip #{i.id}: confidence #{format('%.2f', i.confidence)} is below #{format('%.2f', threshold)}"
          elsif dry_run
            @out.puts "would promote #{i.id} (#{format('%.2f', i.confidence)}, from #{i.change})"
          else
            chosen << i
            @out.puts "✓ pass promoted #{i.id} (#{format('%.2f', i.confidence)}, from #{i.change})"
          end
        end
        unless chosen.empty? || dry_run
          Learning.promote!(@root, chosen)
          @out.puts "wrote #{Learning::RULES} through change #{slug}; commit it with this change's record"
        end
        0
      else
        raise ArgumentError, "Usage: soft-foundry learn <list|promote> [--min-confidence X] [--dry-run]"
      end
    end

    PHASE_RUN_USAGE = "soft-foundry phase run <phase> [--change SLUG] [--shell claude|codex|grok | --panel SHELL,SHELL[,...] [--max-rounds N] [--shell-arg SHELL=ARG]...] [--dry-run] [-- shell args...]"
    PHASE_REOPEN_USAGE = "soft-foundry phase reopen <phase> --reason TEXT [--docs-only] [--change SLUG]"
    PHASE_SEAL_USAGE = "soft-foundry phase seal <phase> [--change SLUG]"
    PHASE_USAGE = "#{PHASE_RUN_USAGE}\n       #{PHASE_REOPEN_USAGE}\n       #{PHASE_SEAL_USAGE}"

    # `phase reopen <phase> --reason TEXT`: reset the phase and everything
    # downstream so each can be run again. State only; no evidence is touched.
    def phase_reopen
      target = @argv.shift or raise ArgumentError, "Usage: #{PHASE_REOPEN_USAGE}"
      slug = option("--change") || current_slug
      reason = option("--reason")
      docs_only = flag("--docs-only")
      raise TargetError, "unknown option(s): #{@argv.join(' ')}" unless @argv.empty?
      raise ArgumentError, "--reason is required: say why the phase is being reopened (it is kept in the record)" if reason.nil?

      record = load_record(slug)
      phase = plane.phase(target) or raise TargetError, "unknown phase '#{target}'; lifecycle phases: #{plane.phases.map(&:id).join(', ')}"
      result = PhaseReopen.new(@root, plane: plane, git: git, record: record).call(phase, reason: reason, docs_only: docs_only)
      print_reopen(result)
      0
    end

    def print_reopen(result, automatic: nil)
      label = automatic ? "automatic: #{automatic}" : "manual"
      label += ", documentation-only: verify, evaluate and attack evidence kept; the remediation seal refuses any path outside documentation" if result.entry["docs_only"]
      @out.puts "phase reopen: reopened #{result.phase.id} (#{label})"
      result.reset.each { |p| @out.puts "phase reopen: reset #{p.id}" }
    end

    # `phase run <phase>`: one lifecycle phase in a fresh coding-shell
    # session, stamped with how it ran, gated when it returns.
    def phase
      sub = @argv.shift
      return phase_reopen if sub == "reopen"
      return phase_seal if sub == "seal"
      raise ArgumentError, "Usage: #{PHASE_USAGE}" unless sub == "run"
      target = @argv.shift or raise ArgumentError, "Usage: #{PHASE_USAGE}"
      slug = option("--change") || current_slug
      chosen = option("--shell")
      panel_spec = option("--panel")
      rounds_given = option("--max-rounds")
      shell_arg_values = options("--shell-arg")
      dry_run = flag("--dry-run")
      parallel = flag("--parallel")
      raise TargetError, "--env takes its value as the next argument (--env NAME=VALUE), not joined with =" if @argv.any? { |a| a.start_with?("--env=") }
      env_specs = options("--env")
      hide_env_values(env_specs)
      extra = []
      if (i = @argv.index("--"))
        extra = @argv[(i + 1)..]
        @argv = @argv[0...i]
      end
      # With --parallel the phases are positional: every word left that is not an option.
      named = [target]
      if parallel
        named += @argv.reject { |a| a.start_with?("-") }
        @argv = @argv.select { |a| a.start_with?("-") }
      end
      raise TargetError, "unknown option(s): #{@argv.join(' ')}" unless @argv.empty?
      if parallel
        panel = panel_spec || rounds_given || !shell_arg_values.empty?
        return parallel_run(slug, named, env_specs, chosen: chosen, panel: panel, extra: extra, dry_run: dry_run)
      end

      record = load_record(slug)
      phase = plane.phase(target) or raise TargetError, "unknown phase '#{target}'; lifecycle phases: #{plane.phases.map(&:id).join(', ')}"
      if panel_spec || rounds_given || !shell_arg_values.empty?
        raise TargetError, "--max-rounds and --shell-arg apply only with --panel" unless panel_spec
        return panel_run(record, phase, panel_spec, rounds_given, chosen, extra, dry_run, shell_arg_values)
      end
      runner = PhaseRunner.new(@root, plane: plane, git: git, record: record)
      if (why = runner.refusal(phase))
        @err.puts "#{slug}: cannot run #{phase.id}: #{why}"
        return EXIT_TARGET
      end
      stale = runner.stale_complete?(phase)
      stale_sha = stale ? record.handoff(phase)["commit_sha"].to_s[0, 7] : nil
      # Without --shell, a phase whose skill prefers a different provider
      # from the phases that wrote the code gets one; the line says why.
      shell_name = chosen
      unless shell_name
        choice = runner.default_shell(phase)
        shell_name = choice.shell
        (choice.line.start_with?("!") ? @err : @out).puts(choice.line) if choice.line
      end
      launch = runner.launch(phase, shell: shell_name, extra: extra, env: ParallelRun.expand(ParallelRun.parse_env(env_specs), phase.id))
      guard_warning(shell_name, plane.skill(phase.skill).name)
      if dry_run
        if stale
          @out.puts "phase reopen: would reopen #{phase.id} (automatic: evidence stale at #{stale_sha})"
          ([phase] + plane.downstream(phase)).sort_by { |p| plane.phases.index(p) }.select { |p| record.phase_status(p) != "pending" }.each { |p| @out.puts "phase reopen: would reset #{p.id}" }
        end
        @out.puts "would run #{phase.id} of #{slug} with: #{launch.executable} #{launch.args.map { |a| a == launch.prompt ? '<prompt>' : Shellwords.escape(a) }.join(' ')}"
        @out.puts "--- prompt ---"
        @out.puts launch.prompt
        return 0
      end

      billing_notice(shell: shell_name)
      if stale
        result = PhaseReopen.new(@root, plane: plane, git: git, record: record).call(phase, reason: runner.stale_reason(phase), source: "auto")
        print_reopen(result, automatic: "evidence stale at #{stale_sha}")
      end
      runner.begin!(phase, launch)
      @out.puts "running #{phase.id} of #{slug} in a fresh #{shell_name} session (#{plane.skill(phase.skill).name} skill); executed_by recorded in #{relative(record.handoff_path(phase))}"
      @out.flush
      @err.flush
      since = record.handoff(phase).dig("executed_by", "started_at")
      status = (@runner || method(:spawn_shell)).call(launch)
      learned = launch.session_id ? nil : runner.recorded_session(SessionLedger.new(SessionLedger.default_path), shell: shell_name, since: since)
      runner.finish!(phase, status, session_id: learned)
      @out.puts "#{shell_name} exited #{status}"
      marked = mark_blocked(runner, phase)
      result = Gate.new(record, git: git).evaluate(phase)
      print_result(result)
      sealed = false
      if status.zero? && !marked && !result.failed?
        sealed = seal_after_run(record, phase)
      end
      print_advisories(record)
      return EXIT_TARGET unless status.zero?
      marked || result.failed? || !sealed ? 2 : 0
    end

    # `phase seal <phase> [--change SLUG]`: gate the phase and, on pass,
    # commit its directory and the record's metadata (PhaseSeal).
    def phase_seal
      target = @argv.shift or raise ArgumentError, "Usage: #{PHASE_SEAL_USAGE}"
      slug = option("--change") || current_slug
      raise TargetError, "unknown option(s): #{@argv.join(' ')}" unless @argv.empty?
      record = load_record(slug)
      phase = plane.phase(target) or raise TargetError, "unknown phase '#{target}'; lifecycle phases: #{plane.phases.map(&:id).join(', ')}"
      result = PhaseSeal.new(@root, plane: plane, git: git, record: record).call(phase)
      print_result(result.gate) if result.gate && result.outcome == :gate_failed
      result.lines.each { |line| (result.outcome == :refused ? @err : @out).puts line }
      case result.outcome
      when :sealed, :already_sealed then 0
      when :refused then EXIT_TARGET
      else 2
      end
    end

    # Seals a phase a run just finished. The runner is the authority here,
    # so the session marker is not consulted. True when the phase is in
    # history afterwards; otherwise the lines say why it is not.
    def seal_after_run(record, phase)
      if record.phase_status(phase) != "complete"
        @out.puts "#{phase.output} is not sealed: the session left its handoff #{record.phase_status(phase) || 'missing'}; complete it and run `soft-foundry phase seal #{phase.id}`, or run the phase again"
        return false
      end
      result = PhaseSeal.new(@root, plane: plane, git: git, record: record, env: {}).call(phase)
      result.lines.each { |line| @out.puts line }
      %i[sealed already_sealed].include?(result.outcome)
    end

    # Sets a phase the session left complete-with-blocking to blocked and
    # says so (`blocked: <phase> has N blocking item(s)`). True when it did.
    # A failed write leaves the handoff as written and warns, so the gate
    # still reports it.
    def mark_blocked(runner, phase)
      count = runner.mark_blocked!(phase)
      return false unless count
      @out.puts "blocked: #{phase.id} has #{count} blocking item(s); status set to blocked, redo the phase once they are resolved"
      true
    rescue StandardError => e
      @err.puts "warn: could not mark #{phase.id} blocked: #{Display.safe(e.message.lines.first.to_s.strip)}; the handoff is left as written (complete with blocking items, which the gate refuses): fix the cause, then set its status to blocked by hand or redo the phase"
      false
    end

    # An --env value is on this process's command line, which `ps` shows to
    # every user of the machine. Once the arguments are parsed the title is
    # rewritten with each value masked (the window before this is
    # microseconds; shell history is the person's own to manage).
    def hide_env_values(specs)
      return if specs.empty?
      masked = @original_argv.each_with_index.map do |arg, i|
        previous = i.positive? ? @original_argv[i - 1] : nil
        previous == "--env" && arg.include?("=") ? "#{arg.partition('=').first}=***" : arg
      end
      Process.setproctitle(["soft-foundry", *masked].join(" "))
    end

    # Says on stderr when the session's tool calls will not be checked
    # against the skill's permissions.
    def guard_warning(shell_name, skill_name)
      # Grok runs the Claude Code guard entry, and only in a folder it trusts.
      installer = shell_name == "grok" ? "claude" : shell_name
      if !PhaseRunner::HOOKED_SHELLS.include?(shell_name)
        @err.puts "! warn guard: #{shell_name} has no hook mechanism, so the #{skill_name} skill's permissions are policy only for this session"
      elsif (installer == "claude" && Hooks.claude_installed?(@root).nil?) || (installer == "codex" && Hooks.codex_installed?(@root).nil?)
        @err.puts "! warn guard: the guard hook is not installed for #{shell_name}, so the session's tool calls will not be checked against the #{skill_name} skill's permissions (`soft-foundry hooks install --#{installer}`)"
      elsif shell_name == "grok"
        @err.puts "! warn guard: grok runs the guard hook from .claude/settings.json only in a folder it trusts (/hooks-trust or --trust)"
      end
    end

    # `phase run <phase> <phase>... --parallel [--env NAME=VALUE]...`: the
    # isolated phases named, at once, each in its own fresh session. Every
    # refusal is decided before anything is written or started.
    def parallel_run(slug, names, env_specs, chosen:, panel:, extra:, dry_run:)
      refuse = ->(why) { @err.puts "#{slug}: cannot run #{names.join(' ')} in parallel: #{why}"; EXIT_TARGET }
      return refuse.call("--parallel cannot be combined with --panel, --max-rounds, or --shell-arg; a panel runs one phase with several shells") if panel

      record = load_record(slug)
      phases = names.map do |n|
        plane.phases.find { |p| p.id == n } or raise TargetError, "unknown phase '#{n}'; lifecycle phases: #{plane.phases.map(&:id).join(', ')}"
      end
      return refuse.call("--parallel needs two or more phases; for one phase run `soft-foundry phase run #{names.first}`") if phases.size < 2
      dup = phases.find { |p| phases.count(p) > 1 }
      return refuse.call("#{dup.id} is named twice; name each phase once") if dup
      isolated = plane.isolated_phases
      return refuse.call("no isolated_phases declared in .ai/workflow.yml; add the list of phases that write only their own directory (for example evaluate and attack)") if isolated.empty?
      outside = phases.reject { |p| isolated.include?(p) }
      unless outside.empty?
        return refuse.call("#{outside.map(&:id).join(', ')} #{outside.size == 1 ? 'is' : 'are'} not in isolated_phases (.ai/workflow.yml: #{isolated.map(&:id).join(', ')}); only phases that write nothing outside their own directory may run side by side")
      end
      env = ParallelRun.parse_env(env_specs)
      phases = phases.sort_by { |p| plane.phases.index(p) }
      runner = PhaseRunner.new(@root, plane: plane, git: git, record: record)
      phases.each do |p|
        if (why = runner.refusal(p, named: phases))
          @err.puts "#{slug}: cannot run #{p.id}: #{why}"
          return EXIT_TARGET
        end
      end

      shells = phases.to_h do |p|
        name = chosen
        unless name
          choice = runner.default_shell(p)
          name = choice.shell
          (choice.line.start_with?("!") ? @err : @out).puts(choice.line) if choice.line
        end
        [p, name]
      end
      start_head = git.repository? ? git.head_sha : nil
      launches = phases.map do |p|
        runner.launch(p, shell: shells[p], extra: extra, env: ParallelRun.expand(env, p.id).merge(PhaseRunner::PARALLEL_ENV => "1"), parallel_head: start_head)
      end
      phases.each { |p| guard_warning(shells[p], plane.skill(p.skill).name) }
      stale = phases.select { |p| runner.stale_complete?(p) }
      if env.empty?
        @err.puts "warn: isolation of what the sessions share (a database, a port, a cache, a file) is the adopter's responsibility, and this run passed no --env; give each session its own with --env NAME=VALUE, using {phase} for a distinct value"
      end

      if dry_run
        stale.each { |p| @out.puts "phase reopen: would reopen #{p.id} (automatic: evidence stale at #{record.handoff(p)['commit_sha'].to_s[0, 7]})" }
        launches.zip(phases).each do |l, p|
          @out.puts "would run #{p.id} of #{slug} with: #{l.executable} #{l.args.map { |a| a == l.prompt ? '<prompt>' : Shellwords.escape(a) }.join(' ')}"
        end
        @out.puts "parallel: would set #{(env.keys + ['SOFT_FOUNDRY_PHASE', 'SOFT_FOUNDRY_PARALLEL']).join(', ')} in each session (values are not shown)"
        return 0
      end

      shells.values.uniq.each { |s| billing_notice(shell: s) }
      # An earlier reopen may already have reset a later named phase, so staleness is read again.
      phases.each do |p|
        next unless runner.stale_complete?(p)
        sha = record.handoff(p)["commit_sha"].to_s[0, 7]
        result = PhaseReopen.new(@root, plane: plane, git: git, record: record).call(p, reason: runner.stale_reason(p), source: "auto")
        print_reopen(result, automatic: "evidence stale at #{sha}")
      end
      launches.zip(phases).each { |l, p| runner.begin!(p, l) }
      @out.puts "parallel: running #{phases.map(&:id).join(', ')} of #{slug} at once, each in its own fresh session; executed_by recorded in each handoff"
      @out.flush
      @err.flush
      started = Time.now.utc.iso8601
      outcomes = ParallelRun.new(@root, runner: @runner).run(launches)
      ledger = SessionLedger.new(SessionLedger.default_path)
      failed_start = []
      marked_blocked = false
      outcomes.zip(phases).each do |o, p|
        learned = o.launch.session_id ? nil : runner.recorded_session(ledger, shell: o.launch.shell, since: started)
        begin
          runner.finish!(p, o.status, session_id: learned)
          marked_blocked = true if mark_blocked(runner, p)
        rescue StandardError => e
          failed_start << p
          @err.puts "phase #{p.id}: could not record the result: #{e.message.lines.first.to_s.strip}"
        end
      end

      # Sessions were told not to commit, so HEAD moving during the run is
      # theirs to explain; measured before the runner's own sealing commits.
      moved = git.repository? && start_head && git.head_sha != start_head
      @err.puts "warn: HEAD moved from #{start_head[0, 7]} to #{git.head_sha[0, 7]} during the run; the phases record #{start_head[0, 7]}, so their evidence is bound to a commit that is no longer HEAD (sessions were told not to commit); inspect the new commits" if moved
      passed = 0
      gate_failed = false
      blocked_by_session = false
      # Gated and sealed in lifecycle order, so a later phase's predecessor
      # is recorded before that phase is gated.
      outcomes.zip(phases).each do |o, p|
        @out.puts "phase #{p.id}: could not run: #{o.error}" if o.error
        @out.puts "phase #{p.id}: #{o.launch.shell} exited #{o.status}"
        result = Gate.new(record, git: git).evaluate(p)
        print_result(result)
        gate_failed ||= result.failed?
        blocked_by_session ||= record.phase_status(p) == "blocked"
        ok = o.status.zero? && !result.failed? && !failed_start.include?(p) && !moved
        ok &&= seal_after_run(record, p)
        @out.puts "phase #{p.id}: not sealed" unless ok || record.phase_status(p) == "complete"
        passed += 1 if ok
        @out.puts "phase #{p.id}: #{ok ? 'pass' : 'fail'}"
      end
      @out.puts "parallel: #{phases.size} phases run, #{passed} passed and sealed, #{phases.size - passed} failed"
      if passed.zero?
        first_open = plane.phases.find { |p| record.phase_status(p) != "complete" && !(record.phase_status(p) == "pending" && record.skippable?(p)) }
        record.update_metadata { |m| m["current_phase"] = first_open.id } if first_open
      end
      print_advisories(record)
      return EXIT_TARGET if moved || outcomes.any? { |o| !o.status.zero? } || !failed_start.empty?
      marked_blocked || gate_failed || blocked_by_session || passed < phases.size ? 2 : 0
    end

    # `phase run <phase> --panel SHELL,SHELL`: the phase as a panel.
    def panel_run(record, phase, spec, rounds_given, chosen, extra, dry_run, shell_arg_values = [])
      refuse = ->(why) { @err.puts "✗ fail panel: #{record.slug}: cannot run #{phase.id} as a panel: #{why}"; EXIT_TARGET }
      return refuse.call("--panel and --shell cannot be given together; the panel names its shells") if chosen
      unless plane.panel_phases.include?(phase)
        return refuse.call("#{phase.id} is not a panel phase (panel_phases in .ai/workflow.yml: #{plane.panel_phases.map(&:id).join(', ')})")
      end
      rounds = rounds_given ? Integer(rounds_given, exception: false) : Panel::DEFAULT_ROUNDS
      return refuse.call("--max-rounds takes a whole number from 1 to #{Panel::MAX_ROUNDS}") unless rounds&.between?(1, Panel::MAX_ROUNDS)
      members = begin
        Panel.members(spec)
      rescue ArgumentError => e
        return refuse.call(e.message)
      end
      shell_args = begin
        Panel.shell_args(shell_arg_values)
      rescue ArgumentError => e
        return refuse.call(e.message)
      end
      runner = PhaseRunner.new(@root, plane: plane, git: git, record: record)
      if (why = runner.refusal(phase))
        return refuse.call(why)
      end
      panel = Panel.new(@root, plane: plane, record: record, phase: phase, members: members, max_rounds: rounds, extra: extra, shell_args: shell_args)
      @out.puts "panel: #{members.map { |m| "#{m.name} (#{m.shell}, #{m.provider})" }.join(', ')}"
      @out.puts "panel: at most #{rounds} argument #{rounds == 1 ? 'round' : 'rounds'}; at most #{panel.max_sessions} sessions; the first member writes the consensus"
      if dry_run
        panel.plan_launches.each do |l|
          @out.puts "would run #{l.member} #{l.stage} with: #{l.executable} #{l.args.map { |a| a == l.prompt ? '<prompt>' : Shellwords.escape(a) }.join(' ')}"
        end
        panel.cleanup
        return 0
      end
      # Every member's shell must be found before any member starts.
      unless @panel_launcher
        members.map(&:shell).uniq.each do |s|
          Shell.resolve(s)
        rescue RuntimeError => e
          panel.cleanup
          return refuse.call(e.message)
        end
      end

      members.map(&:shell).uniq.each { |s| billing_notice(shell: s) }
      started = Time.now.utc
      meta_path = File.join(record.dir, "metadata.yml")
      meta = record.metadata
      previous = meta["current_phase"]
      unless previous == phase.id
        meta["current_phase"] = phase.id
        File.write(meta_path, YAML.dump(meta))
      end
      @out.puts "running #{phase.id} of #{record.slug} as a panel; drafts in #{relative(panel.dir)}"
      @out.flush
      @err.flush
      outcome = panel.run(@panel_launcher || method(:spawn_panel), say: ->(line) { @out.puts line }, warn: ->(line) { @err.puts line })
      handoff_path = record.handoff_path(phase)
      h = record.handoff(phase) || {}
      h["panel"] = panel.block(outcome)
      h["executed_by"] = { "runner" => "soft-foundry phase run --panel", "shell" => members.first.shell, "fresh_context" => true,
                           "started_at" => started.iso8601, "finished_at" => Time.now.utc.iso8601,
                           "exit_status" => outcome.consensus_status || 1,
                           "previous_phase" => previous, "session_id" => members.first.session_id, "cwd" => @root }
      unless outcome.failures.empty?
        h["status"] = "blocked"
        h["blocking"] = Array(h["blocking"]) + outcome.failures.map { |f| "panel failed: #{f}" }
      end
      if outcome.outcome == "split" && outcome.failures.empty?
        h["status"] = "blocked"
        blocking = Array(h["blocking"])
        blocking << "panel split: the panel did not agree after #{outcome.rounds} rounds; a person decides between the positions in #{phase.output}/panel/ARGUMENT.md" unless blocking.any? { |b| b.to_s.start_with?("panel split") }
        h["blocking"] = blocking
      end
      File.write(handoff_path, YAML.dump(h))
      if outcome.outcome == "split" && outcome.failures.empty?
        meta = record.metadata
        meta["status"] = "awaiting_human"
        File.write(meta_path, YAML.dump(meta))
        @err.puts "! warn panel: split after #{outcome.rounds} #{outcome.rounds == 1 ? 'round' : 'rounds'}; the change is parked at awaiting_human until a person records the decision under human_decisions (boundary: panel split)"
      end
      outcome.failures.each { |f| @err.puts "✗ fail panel: #{f}" }
      result = Gate.new(record, git: git).evaluate(phase)
      print_result(result)
      sealed = outcome.outcome == "agreed" && outcome.failures.empty? && !result.failed? && seal_after_run(record, phase)
      print_advisories(record)
      return EXIT_TARGET if outcome.outcome != "agreed" || !outcome.failures.empty?
      result.failed? || !sealed ? 2 : 0
    end

    # Starts each launch as a child process with its panel environment, all
    # at once, and waits for every one. Output is the member's own.
    def spawn_panel(launches)
      executables = launches.map { |l| Shell.resolve(l.executable) }
      pids = launches.zip(executables).map do |l, executable|
        Process.spawn(l.env, executable, *l.args, chdir: @root)
      end
      pids.map do |pid|
        Process.wait(pid)
        $?.exitstatus || 1
      end
    end

    # Runs the coding shell as a child with inherited stdio, in the
    # repository root, and returns its exit status.
    def spawn_shell(launch)
      executable = Shell.resolve(launch.executable)
      pid = Process.spawn(launch.env, executable, *launch.args, chdir: @root)
      Process.wait(pid)
      $?.exitstatus || 1
    end

    # The PreToolUse guard. Reads the hook payload from stdin, decides, and
    # answers the way Claude Code expects: exit 2 with the reason on stderr
    # to refuse, exit 0 to allow. In warn mode a violation is reported on
    # stderr and allowed. Every violation is appended to the guard log.
    def guard
      after = flag("--after")
      # The hook runs in the shell's current directory; the repository is
      # its top level, wherever the shell has moved to.
      top = Git.new(@root).toplevel
      if top && File.expand_path(top) != @root
        @root = File.expand_path(top)
        @plane = nil
        @git = nil
      end
      # The post-call check restores first and reads the mode afterwards,
      # since the change it undoes may be to the mode itself.
      return guard_after(Guard.new(@root, plane: plane, git: git)) if after
      mode, = Guard.mode(@root)
      guard = Guard.new(@root, plane: plane, git: git)
      payload = begin
        JSON.parse(@input.read.to_s)
      rescue JSON::ParserError
        nil
      end
      if mode == "off"
        # Say nothing and decide nothing, but record the state before a
        # shell command with the mode, so the post-call check knows the
        # guard was off before the command rather than switched off by it.
        guard.record_baseline!(mode: mode, call_id: payload["tool_use_id"]) if payload.is_a?(Hash) && Guard::SHELL_TOOLS.include?(payload["tool_name"].to_s)
        return 0
      end
      unless payload.is_a?(Hash) && payload["tool_name"]
        @err.puts "#{mode == 'block' ? '✗ fail' : '! warn'} guard: could not read the tool call from stdin#{mode == 'block' ? '; refusing it' : ''}"
        return mode == "block" ? 2 : 0
      end
      tool = payload["tool_name"].to_s
      input = payload["tool_input"].is_a?(Hash) ? payload["tool_input"] : {}
      # Only a shell call has a post-call check, so only a shell call
      # records the baseline that check restores to.
      guard.record_baseline!(mode: mode, call_id: payload["tool_use_id"]) if Guard::SHELL_TOOLS.include?(tool)
      decision = begin
        guard.decide(tool, input)
      rescue StandardError => e
        # Fail closed: whatever stops the guard from deciding is a refusal in block mode.
        Guard::Decision.new(outcome: :violation, reason: "could not be decided (#{e.class}); refusing it", skill: nil, paths: [])
      end
      return 0 unless decision.violation?
      guard.log(decision, mode: mode, tool_name: tool)
      where = decision.paths.empty? ? tool : "#{tool} #{decision.paths.join(', ')}"
      because = decision.skill ? "the #{decision.skill} skill's permissions.yml does not allow it" : "the guard refuses what it cannot decide"
      if mode == "block"
        @err.puts "✗ fail guard: #{where} #{decision.reason}; #{because} (mode: block, .ai/policies/enforcement.yml; a maintainer's machine-local override is documented in README.md)"
        2
      else
        @err.puts "! warn guard: #{where} #{decision.reason}; #{because} (mode: warn, logged to #{Guard::LOG})"
        0
      end
    end

    # `guard --after`, the PostToolUse half: anything in the guard's own
    # configuration that changed during the tool call is restored and
    # reported. Only the call's id is read from the payload, to find the
    # baseline that call's pre-call recorded.
    def guard_after(guard)
      payload = begin
        JSON.parse(@input.read.to_s)
      rescue JSON::ParserError
        nil
      end
      result = guard.check_after!(call_id: payload.is_a?(Hash) ? payload["tool_use_id"] : nil)
      mode, = Guard.mode(@root)
      # Nothing to restore is quiet, baseline or not: an overlapping call's
      # check may have consumed the baseline already.
      return 0 if result.restored.empty?
      what = result.restored.empty? ? "nothing changed" : "#{result.restored.join(', ')} changed during the tool call and #{result.restored.size == 1 ? 'was' : 'were'} restored to the state before it"
      note = result.missing_baseline ? "; the pre-call baseline was missing, so the committed policy was used and the machine-local override removed" : ""
      if mode == "block"
        @err.puts "✗ fail guard: #{what}#{note} (tamper logged to #{Guard::LOG}; mode: block)"
        2
      else
        @err.puts "! warn guard: #{what}#{note} (tamper logged to #{Guard::LOG}; mode: warn)"
        0
      end
    end

    def update
      yes = flag("--yes")
      raise TargetError, "unknown option(s): #{@argv.join(' ')}" unless @argv.empty?

      result = (@updater || Updater.new).check
      if result.error
        @out.puts "update: could not check for a new version (#{result.error})"
        return EXIT_TARGET
      end

      @out.puts "current: #{result.current}"
      @out.puts "latest:  #{result.latest}"
      unless result.update_available
        @out.puts "up to date"
        return 0
      end

      unless yes
        @out.puts "a newer version is available; rerun `soft-foundry update --yes` to install it"
        return 0
      end

      @out.puts "installing #{result.latest}..."
      install = (@updater || Updater.new).install!(result.latest)
      @out.puts install.message
      unless install.ok
        @out.puts "update: install failed"
        return EXIT_TARGET
      end
      @out.puts "updated to #{result.latest}"
      installed_here = begin
        File.exist?(File.join(@root, Manifest::PATH)) ? Manifest.load(@root).soft_foundry_version.to_s : ""
      rescue StandardError
        ""
      end
      # The gem is machine-wide; this repository's .ai/ was written by the
      # version that installed it, and only `init` brings that forward.
      if !installed_here.empty? && installed_here != result.latest
        @out.puts ".ai/ here was installed by soft-foundry #{installed_here}; run `soft-foundry init` to bring it up to #{result.latest}"
      end
      0
    end

    # `ui [--port N] [--repo PATH]...`: every Soft Foundry repository with
    # something going on, each change's gates, and what is running, as a
    # page served to this machine only until interrupted. It shows; it
    # changes nothing. The link it prints carries the token the page needs.
    def ui
      port = option("--port") || "0"
      repos = options("--repo").map { |path| File.expand_path(path, @root) }
      raise TargetError, "unknown option(s): #{@argv.join(' ')}" unless @argv.empty?
      raise TargetError, "--port expects a whole number from 0 to 65535; got '#{port}'" unless port.match?(/\A\d{1,5}\z/) && port.to_i <= 65_535
      raise TargetError, "no .ai/workflow.yml here; run `soft-foundry init` first" unless plane.present?

      server = (@ui_server || ->(root, port:, repos:) { UI::Server.new(root, port: port, repos: repos) }).call(@root, port: port.to_i, repos: repos)
      server.start
      @out.puts "ui: serving #{server.url} (read-only; press Ctrl-C to stop)"
      @out.flush
      begin
        server.serve
      rescue SignalException
        nil
      ensure
        server.stop
      end
      @out.puts "ui: stopped"
      0
    end

    # `ps [--json]`: every soft-foundry process running on this machine
    # under this user, in any repository, and the runs this repository's
    # records say were started and never finished.
    def ps
      json = flag("--json")
      raise TargetError, "unknown option(s): #{@argv.join(' ')}" unless @argv.empty?
      data = (@processes || ->(root) { Processes.new(root) }).call(@root).snapshot
      if json
        @out.puts JSON.pretty_generate(data)
        return data["error"] ? EXIT_TARGET : 0
      end
      raise TargetError, data["error"] if data["error"]

      running = data["processes"].reject { |p| p["self"] }
      @out.puts(running.empty? ? "running: no soft-foundry processes" : "running: #{running.size} soft-foundry #{running.size == 1 ? 'process' : 'processes'}")
      running.each do |p|
        parts = ["pid #{p['pid']}", [p["command"], (p["phase"] unless p["command"] == "ui")].compact.join(" ")]
        parts << "change #{p['change']}" if p["change"]
        parts << "port #{p['port']}" if p["port"]
        parts << "shell #{p['shell']}#{p['session'] ? " (session pid #{p['session']['pid']})" : ''}" if p["shell"]
        parts << (p["here"] ? "in this repository" : "in #{p['repository'] || 'an unknown directory'}")
        parts << "since #{p['started_at']}" if p["started_at"]
        @out.puts "  #{parts.join('  ')}"
      end
      shells = Array(data["sessions"])
      @out.puts(shells.empty? ? "sessions: no coding shells open in Soft Foundry repositories" : "sessions: #{shells.size} coding #{shells.size == 1 ? 'shell' : 'shells'} open in Soft Foundry repositories")
      shells.each do |s|
        parts = ["pid #{s['pid']}", s["shell"]]
        parts << "terminal #{s['terminal']}" if s["terminal"]
        parts << (s["change"] ? "change #{s['change']}#{s['phase'] || s['status'] ? " (#{[s['phase'] && "phase #{s['phase']}", s['status']].compact.join(', ')})" : ''}" : "no change record for its branch")
        parts << "branch #{s['branch']}" if s["branch"]
        parts << (s["here"] ? "in this repository" : "in #{s['repository'] || 'an unknown directory'}")
        parts << "since #{s['started_at']}" if s["started_at"]
        @out.puts "  #{parts.join('  ')}"
      end
      stopped = data["recorded_runs"].reject { |r| r["live"] }
      unless stopped.empty?
        @out.puts "recorded as started by phase run with no process found: #{stopped.size}"
        stopped.each do |r|
          @out.puts "  ! warn change #{r['change']} phase #{r['phase']}: started #{r['started_at']} (#{r['shell']}) and never finished; the session may have been interrupted"
        end
      end
      0
    end

    def print_result(result)
      @out.puts "#{result.phase.output}  #{result.status}  #{result.failed? ? 'FAIL' : (result.skipped? ? 'SKIP' : 'PASS')}"
      result.checks.each do |c|
        mark = { pass: "✓ pass", fail: "✗ fail", warn: "! warn", skip: "- skip" }.fetch(c.outcome)
        first, *rest = c.detail.to_s.lines(chomp: true)
        @out.puts "  #{mark} #{c.name}#{first.to_s.empty? ? '' : ": #{first}"}"
        rest.each { |line| @out.puts "      #{line}" }
      end
    end

    # Go-live advisories: what a person should address before this change
    # ships. Printed with a status word per line and never affects the exit
    # code; see .ai/rules/accessibility.md and Advisory.
    def print_advisories(record)
      notices = Advisory.new(record, git: git).notices
      return if notices.empty?
      word = notices.size == 1 ? "issue" : "issues"
      @out.puts "advisory: #{notices.size} #{word} to address before #{record.slug} goes live (informational, does not block the gate)"
      notices.each { |n| @out.puts "  ! warn #{n.area}: #{n.message}" }
    end

    def summarize(result)
      return "" if result.skipped?
      return "FAIL: #{result.checks.select { |c| c.outcome == :fail }.map(&:name).join(', ')}" if result.failed?
      "ok"
    end

    def current_slug
      raise "not a git repository; pass --change SLUG" unless git.repository?
      branch = git.branch
      slug = branch.to_s.sub(%r{\Achange/}, "")
      candidates = [branch, slug].compact.uniq
      found = candidates.find { |c| File.exist?(File.join(@root, "changes", c.to_s, "metadata.yml")) }
      found or raise "no change record for branch '#{branch}'; run `soft-foundry change new <slug>` or pass --change SLUG"
    end

    def index = @index ||= ChangeIndex.new(@root, plane: plane, git: git)
    def snapshot = @snapshot ||= Snapshot.new(@root, plane: plane, git: git, index: index)
    def load_record(slug) = index.record(slug)
    def list_changes = index.slugs

    # --- sessions -----------------------------------------------------------

    # `session log --shell X`: the prompt hook. Silent, and 0 whatever
    # happens, because its output can reach the agent's context and a
    # fault in it must never block a prompt.
    def session_log
      sub = @argv.shift
      shell = option("--shell")
      return 0 unless sub == "log"
      payload = JSON.parse(@input.read(SessionLedger::MAX_INPUT).to_s)
      SessionLedger.new(SessionLedger.default_path).record(payload, shell: shell)
      0
    rescue StandardError, ScriptError
      0
    end

    def sessions
      change = option("--change")
      phase = option("--phase")
      agent = option("--agent")
      limit = Integer(option("--limit") || 20)
      json = flag("--json")
      unknown = @argv.select { |a| a.start_with?("--") }
      raise TargetError, "unknown option(s): #{unknown.join(' ')}" unless unknown.empty?
      ledger = SessionLedger.new(SessionLedger.default_path)
      found = ledger.search(words: @argv, change: change, phase: phase, agent: agent)
      shown = found.first(limit).map { |e| e.merge("status" => SessionLedger.status(e), "resume" => SessionLedger.resume_command(e)) }
      if json
        @out.puts JSON.pretty_generate(shown)
        return 0
      end
      if shown.empty?
        @out.puts "sessions: none found"
        if File.file?(ledger.path)
          @out.puts "sessions: #{ledger.entries.size} recorded in #{tilde(ledger.path)}; try fewer words or no filters"
        else
          @out.puts "sessions: no ledger at #{tilde(ledger.path)} yet; record every coding session with `soft-foundry hooks install --sessions`"
        end
        return 0
      end
      @out.puts "sessions: #{found.size} recorded #{found.size == 1 ? 'session matches' : 'sessions match'}#{found.size > shown.size ? " (showing the newest #{shown.size}; --limit N for more)" : ''} (ledger: #{tilde(ledger.path)})"
      shown.each do |e|
        @out.puts "session: #{e['last_at'].to_s.sub('T', ' ').sub(/:\d\dZ\z/, ' UTC')} #{e['agent']} #{e['status']}"
        place = [("branch #{e['branch']}" if e["branch"]), ("change #{e['change']}" if e["change"]), ("phase #{e['phase']}" if e["phase"])].compact
        @out.puts "  where: #{tilde(e['cwd'].to_s)}#{place.empty? ? '' : " (#{place.join(', ')})"}"
        @out.puts "  first: #{e['first_prompt']}" unless e["first_prompt"].to_s.empty?
        @out.puts "  latest: #{e['latest_prompt']}" unless e["latest_prompt"].to_s.empty? || e["latest_prompt"] == e["first_prompt"]
        @out.puts "  resume: #{e['resume']}"
      end
      0
    end

    # `resume <change> [phase]`: the newest session's resume command, for
    # pasting. It never starts the session itself.
    def resume
      agent = option("--agent")
      change = @argv.shift or raise ArgumentError, "Usage: soft-foundry resume <change> [phase] [--agent claude|codex|grok]"
      phase = @argv.shift
      raise TargetError, "unknown option(s): #{@argv.join(' ')}" unless @argv.empty?
      entry = SessionLedger.new(SessionLedger.default_path).latest(change: change, phase: phase, agent: agent)
      unless entry
        scope = [("in phase #{phase}" if phase), ("by #{agent}" if agent)].compact.join(" ")
        @err.puts "resume: no recorded session for change #{change}#{scope.empty? ? '' : " #{scope}"}; list what is recorded with `soft-foundry sessions --change #{change}`"
        return EXIT_TARGET
      end
      @out.puts SessionLedger.resume_command(entry)
      0
    end

    def install_sessions
      Hooks.install_sessions(Dir.home).each do |action, path, note|
        case action
        when :installed then @out.puts "installed session hook in #{tilde(path)} (UserPromptSubmit, #{note})"
        when :skill then @out.puts "installed find-session skill in #{tilde(path)}"
        when :skipped then @out.puts "skip #{tilde(path)}: a find-session skill not written by soft-foundry is already there"
        end
      end
      @out.puts "codex runs a user hook only after you review and trust it: open codex and run /hooks"
      @out.puts "ledger: #{tilde(SessionLedger.default_path)} (each session is recorded from its next prompt; `soft-foundry sessions` to look one up)"
    end

    def uninstall_sessions
      removed = Hooks.uninstall_sessions(Dir.home)
      @out.puts "no session hook installed in #{tilde(File.join(Dir.home, '.claude'))}, .codex, or .grok" if removed.empty?
      removed.each do |action, path, _|
        @out.puts(action == :skill ? "removed find-session skill from #{tilde(path)}" : "removed session hook from #{tilde(path)}")
      end
      @out.puts "ledger kept: #{tilde(SessionLedger.default_path)} (delete it yourself to forget recorded sessions)"
    end

    def session_hook_line
      installed = Hooks.sessions_installed(Dir.home)
      missing = Hooks::SESSION_AGENTS - installed
      if installed.empty?
        "! warn session hook (not installed; optional: `soft-foundry hooks install --sessions` records every coding session so it can be found and resumed)"
      else
        "✓ pass session hook (installed for #{installed.join(', ')}#{missing.empty? ? '' : "; not installed for #{missing.join(', ')}"}; ledger: #{tilde(SessionLedger.default_path)})"
      end
    end

    def tilde(path)
      home = Dir.home
      path.to_s == home || path.to_s.start_with?("#{home}/") ? "~#{path.to_s.delete_prefix(home)}" : path.to_s
    end

    def relative(path)
      path.delete_prefix("#{@root}/")
    end

    def help
      @out.puts <<~TEXT
        Soft Foundry #{SoftFoundry::VERSION}

        Usage:
          soft-foundry init [options]             install the control plane into this repository, then onboard
              --dry-run  --force  --no-onboard  --root PATH  --allow-non-git
              --maturity scan|deep|off (default scan)  --reassess
          soft-foundry onboard [options]           discover providers, repair agent adapters, assess maturity
              --maturity scan|deep|off (default scan)  --reassess
          soft-foundry doctor                     validate repository bootstrap
          soft-foundry check                      lint the .ai/ control plane
          soft-foundry change new <slug> [--track gated|iterative|light]
                                                  create changes/<slug>/ from phase templates; the track
                                                  defaults to .ai/workflow.yml tracks.default
          soft-foundry change status [slug] [--json]
                                                  show track, phase status, and gate results; --json prints
                                                  the same state with every check, advisory, recorded time,
                                                  and spend entry as JSON (same exit code)
          soft-foundry change list [--json]       list change records; --json prints every record with one
                                                  cell per phase (closed records are not re-gated)
          soft-foundry change vet <slug> [--by NAME]
                                                  iterative track: record the person's acceptance of the
                                                  explored feature, lock the specification at HEAD, and
                                                  make the phases from implementation onward apply
          soft-foundry change reopen <slug> --reason TEXT
                                                  iterative track: send a vetted change back to exploring,
                                                  resetting every phase from implementation onward
          soft-foundry change release [slug] --item ID=DESCRIPTION [--item ...]
                                                  a finished change judged APPROVED or APPROVED_WITH_RESIDUAL_RISK
                                                  that still owes real-world confirmations: status released,
                                                  each owed item recorded (judgment undischarged items are
                                                  carried); `ci` passes a merged released change while items
                                                  are open
          soft-foundry change discharge ITEM-ID --note TEXT [--change SLUG]
                                                  record one open release item as confirmed, with time,
                                                  commit, and note
          soft-foundry change close <slug> [--pr N] [--confirm ID]... [--force]
                                                  mark a merged change's lifecycle closed; refuses if
                                                  unmerged, or if an undischarged item lacks a --confirm ID
                                                  or a PR comment reading "CONFIRMED: <id>"; a released
                                                  change also needs every release item discharged
          soft-foundry change request-discharge <slug> --pr N
                                                  post a PR comment asking a human to confirm each
                                                  undischarged acceptance criterion
          soft-foundry gate <phase|all> [--change SLUG]
                                                  evaluate a phase's completion gate; exits 0 when every
                                                  check passes, 2 when one fails, and 3 when the one phase
                                                  named is pending, in progress, or blocked (nothing to pass)
          soft-foundry scan [path...]             scan .ai/, AGENTS.md, CLAUDE.md, and every change record (or
                                                  the given paths) for invisible Unicode, secret-shaped strings,
                                                  instruction-override phrases, and fetch-and-execute commands
          soft-foundry learn list [--min-confidence X]
                                                  instincts recorded by every change's learning phase,
                                                  highest confidence first
          soft-foundry learn promote [--min-confidence X] [--dry-run]
                                                  copy instincts at or above the threshold (.ai/policies/learning.yml,
                                                  default 0.80) into .ai/rules/learned.md through the change
                                                  record on the current branch
          soft-foundry phase run quality          the code-quality review: a staff software engineer's reading of
                                                  the change after verification. Asked for only where
                                                  .ai/repository.yml sets quality_gate.enabled (medium and high
                                                  risk, gated and iterative tracks); only a classed finding with
                                                  a concrete cost blocks, and it sends the change to remediation
          soft-foundry phase run <phase> [--change SLUG] [--shell claude|codex|grok] [--dry-run] [-- args...]
                                                  run one phase in a fresh coding-shell session with only its
                                                  skill in the prompt; stamps executed_by in the handoff and
                                                  gates the phase when the session returns. Without --shell,
                                                  review and judge pick an installed shell on a different
                                                  provider from implementation and remediation
          soft-foundry phase run <phase> <phase>... --parallel [--env NAME=VALUE]... [--shell ...] [--dry-run]
                                                  run isolated_phases (.ai/workflow.yml, for example evaluate
                                                  and attack) at once, each in its own fresh session; {phase} in
                                                  an --env value becomes the phase id, so each session can have
                                                  its own database or port (isolating what they share is the
                                                  adopter's job); one line per phase, nothing is committed
          soft-foundry phase run <phase> --env NAME=VALUE ...
                                                  --env also applies to a single phase: the variable is in that
                                                  session's environment only, and its value is never printed
          soft-foundry phase reopen <phase> --reason TEXT [--docs-only] [--change SLUG]
                                                  reset the phase and everything downstream to pending so each
                                                  can be run again (any track); evidence files are kept and the
                                                  reset is recorded in phase_reopenings. A stale complete phase
                                                  given to `phase run` is reopened automatically. Past the
                                                  remediation cap (.ai/workflow.yml remediation.max_rounds) a
                                                  reset that includes remediation is refused and the change
                                                  parks at awaiting_human until a person decides. With
                                                  --docs-only (remediate only) verify, evaluate and attack keep
                                                  their evidence and the seal refuses non-documentation paths
          soft-foundry phase seal <phase> [--change SLUG]
                                                  end a phase: gate it and, when every check passes, commit
                                                  its directory and the record's metadata as `Record <slug>
                                                  <phase>` (the pre-commit hook runs). Refuses an incomplete
                                                  handoff, uncommitted code, another session's phase, or the
                                                  wrong branch; `phase run` seals the phase it ran. Later gates
                                                  read a predecessor from this commit
          soft-foundry phase run <phase> --panel SHELL,SHELL[,...] [--max-rounds N] [--shell-arg SHELL=ARG]... [--dry-run]
                                                  run a panel phase (panel_phases in .ai/workflow.yml) as two
                                                  to four agents: independent drafts, turns in ARGUMENT.md
                                                  until they agree, then one consensus output; a split parks
                                                  the change at awaiting_human
          soft-foundry budget status [--change SLUG]
                                                  show billing mode and compare recorded spend against
                                                  .ai/policies/budget.yml (no budget on a subscription)
          soft-foundry budget record --phase P --provider NAME --model NAME
                                     --tokens-in N --tokens-out N [--usd X] [--change SLUG]
                                                  record a phase's spend into the change's ledger; warns
                                                  each time the total passes another warning interval
          soft-foundry budget threshold [USD|off|default]
                                                  show or set how often recorded spend warns (machine-local)
          soft-foundry ui [--port N] [--repo PATH]...
                                                  serve a read-only page on http://127.0.0.1:N/ for every Soft
                                                  Foundry repository with a session or command running, this
                                                  one, and any named with --repo: each repository's changes
                                                  phase by phase, each gate's checks, and what is running. It
                                                  follows the records as they change and stops on Ctrl-C. Open
                                                  the link it prints: it carries the token the page needs
                                                  (N defaults to a free port)
          soft-foundry ps [--json]                list what is running on this machine under your user, in any
                                                  repository: every soft-foundry command, and every claude,
                                                  codex, or grok session open in a repository that has a
                                                  control plane, with its terminal, branch, and the change
                                                  and phase that branch is on; warns about phase runs
                                                  recorded here that never finished
          soft-foundry sessions [WORD...] [--change SLUG] [--phase PHASE] [--agent claude|codex|grok] [--limit N] [--json]
                                                  find recorded coding sessions (any repository, open or finished)
                                                  whose prompts, folder, branch, or change match every word,
                                                  newest first, each with a status word and the exact resume
                                                  command; needs `hooks install --sessions`
          soft-foundry resume <change> [phase] [--agent claude|codex|grok]
                                                  print the newest recorded session's resume command for a
                                                  change (it never starts the session)
          soft-foundry session log --shell claude|codex|grok
                                                  the session hook itself: records the prompt payload on stdin
                                                  in ~/.soft-foundry/sessions.jsonl; prints nothing, always exits 0
          soft-foundry eval [--case ID]... [--json]
                                                  run the harness evals in .ai/harness-evals/cases/: each gate
                                                  case plants a defective change record in a scratch repository
                                                  carrying this control plane and asserts which gate check
                                                  refuses it; one status line per case, then a summary
          soft-foundry eval --live --shell claude|codex|grok [--case ID]... [-- args...]
                                                  also run the live cases: plant a defect in a scratch
                                                  application and run the case's phase in a fresh session
                                                  through `phase run`, passing when its findings name the defect
          soft-foundry ci                         check + harness evals (gate cases) + gate every change record
                                                  (used by CI and pre-commit)
          soft-foundry hooks install              install the pre-commit hook
          soft-foundry hooks install --claude [--local] | --codex
                                                  install the PreToolUse guard into .claude/settings.json
                                                  (or settings.local.json) or .codex/hooks.json so a coding
                                                  shell's tool calls are checked against the active skill's
                                                  permissions.yml (codex: then trust it with /hooks; grok runs the
                                                  claude entry in a folder it trusts)
          soft-foundry hooks install --sessions   install the session hook at user level for Claude Code, Codex,
                                                  and Grok (~/.claude/settings.json, ~/.codex/hooks.json,
                                                  ~/.grok/hooks/) and a find-session skill, so every coding
                                                  session is recorded (codex: then trust it with /hooks)
          soft-foundry hooks uninstall --claude [--local] | --codex | --sessions
                                                  remove only Soft Foundry's guard or session entries
          soft-foundry guard                      the hook itself: reads a tool call from stdin, exits 2 to
                                                  refuse it in block mode; mode from .ai/policies/enforcement.yml,
                                                  .soft-foundry/enforcement.yml, or SOFT_FOUNDRY_GUARD=warn|block|off
          soft-foundry update [--yes]             check the GitHub repository for a newer release; --yes installs
                                                  it under the Ruby that runs soft-foundry (the gem is not on
                                                  RubyGems; a release is a v<version> tag with the gem attached)
          soft-foundry models                     show locally accessible models
          soft-foundry shell claude|codex|grok    launch a coding shell in this repository
          soft-foundry version

        `AGENTS.md` and `.ai/` are canonical. Vendor files such as `CLAUDE.md` only point to them.
      TEXT
    end
  end
end
