# frozen_string_literal: true

module RedmineIssueFieldVisibility
  module Patches
    # Prepended, see ApplicationControllerPatch.
    module TimeReportPatch
      ISSUE_CRITERIA = { 'category' => 'category_id', 'version' => 'fixed_version_id' }.freeze

      private

      # Time spent in projects where the field is hidden is reported as time
      # without a value.
      def load_available_criteria
        super
        hidden = RedmineIssueFieldVisibility.hidden_core_fields(User.current, @project)
        ISSUE_CRITERIA.each do |criterion, field|
          if hidden.include?(field)
            @available_criteria.delete(criterion)
          elsif (visible = RedmineIssueFieldVisibility.visibility_by_project_condition(field))
            @available_criteria[criterion][:sql] = "CASE WHEN #{visible} THEN #{Issue.table_name}.#{field} END"
          end
        end
        @available_criteria
      end
    end
  end
end

Redmine::Helpers::TimeReport.prepend(RedmineIssueFieldVisibility::Patches::TimeReportPatch)
