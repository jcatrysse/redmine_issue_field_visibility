# frozen_string_literal: true

module RedmineIssueFieldVisibility
  module Patches
    # Prepended, see ApplicationControllerPatch.
    module ReportsControllerPatch
      ISSUE_REPORT_ROWS = {
        'fixed_version_id' => :@versions,
        'priority_id' => :@priorities,
        'category_id' => :@categories,
        'assigned_to_id' => :@assignees
      }.freeze

      # "No data to display" for a field hidden in the project, rather than a
      # table with every value and no issues.
      def render_to_body(*args)
        ISSUE_REPORT_ROWS.each { |field, rows| instance_variable_set(rows, []) if hidden_report_field?(field) }
        @rows = [] if hidden_report_field?(@field)
        super
      end

      private

      def issue_report_details_to_csv(field_name, statuses, rows, data)
        super(field_name, statuses, hidden_report_field?(field_name) ? [] : rows, data)
      end

      def hidden_report_field?(field)
        RedmineIssueFieldVisibility.hidden_core_fields(User.current, @project).include?(field)
      end
    end
  end
end

ReportsController.prepend(RedmineIssueFieldVisibility::Patches::ReportsControllerPatch)
