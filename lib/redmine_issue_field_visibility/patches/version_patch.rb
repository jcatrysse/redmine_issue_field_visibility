module RedmineIssueFieldVisibility
  module Patches
    # Prepended, see ApplicationControllerPatch.
    module VersionPatch
      # The sums and the progress over the issues of a version. A shared version
      # has issues of several projects, so the hidden fields are decided per issue.
      module FixedIssues
        def estimated_hours
          shown = with_shown_estimated_hours
          shown.equal?(self) ? super : shown.sum(:estimated_hours).to_f
        end

        def estimated_remaining_hours
          shown = with_shown_estimated_hours
          shown.equal?(self) ? super : shown.sum(IssueQuery::ESTIMATED_REMAINING_HOURS_SQL).to_f
        end

        private

        def with_shown_estimated_hours
          %w(estimated_hours fixed_version_id).inject(self) do |issues, field|
            RedmineIssueFieldVisibility.without_hidden_issues(issues, field)
          end
        end

        # Weighted by the total estimated time of the issues.
        def estimated_average
          RedmineIssueFieldVisibility.hide_values { super }
        end

        def issues_progress(*)
          RedmineIssueFieldVisibility.hide_values { super }
        end
      end

      # Not remembered, unlike in Redmine: depends on the current user.
      def estimated_remaining_hours
        fixed_issues.estimated_remaining_hours
      end

      # Leaves out the time on issues whose target version is hidden.
      def spent_hours
        issues = Issue.where(fixed_version_id: id)
        shown = RedmineIssueFieldVisibility.without_hidden_issues(issues, 'fixed_version_id')
        return super if shown.equal?(issues)

        TimeEntry.joins(:issue).merge(shown).sum(:hours).to_f
      end

      # Leaves out the issues whose target version is hidden. Kept per user, as
      # long as Redmine keeps its own: until the version is reloaded.
      def visible_fixed_issues
        issues = super
        unless issues.equal?(@visible_fixed_issues_without_ifv)
          @visible_fixed_issues_without_ifv = issues
          @visible_fixed_issues_with_ifv = {}
        end
        @visible_fixed_issues_with_ifv[User.current.id] ||=
          RedmineIssueFieldVisibility.without_hidden_issues(fixed_issues.visible, 'fixed_version_id')
      end
    end
  end
end

Version.prepend(RedmineIssueFieldVisibility::Patches::VersionPatch)
FixedIssuesExtension.prepend(RedmineIssueFieldVisibility::Patches::VersionPatch::FixedIssues)
