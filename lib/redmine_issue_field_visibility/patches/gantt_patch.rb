# frozen_string_literal: true

module RedmineIssueFieldVisibility
  module Patches
    # Prepended, see ApplicationControllerPatch.
    module GanttPatch
      # An issue whose target version is hidden is listed like one without.
      def project_issues(project)
        super.each do |issue|
          issue.fixed_version_id = nil if issue.fixed_version_id && issue.hidden_core_field?('fixed_version_id')
        end
      end

      private

      # The assignee and the classes that follow from the dates.
      def html_subject_content(object)
        RedmineIssueFieldVisibility.hide_values { super }
      end
    end
  end
end

Redmine::Helpers::Gantt.prepend(RedmineIssueFieldVisibility::Patches::GanttPatch)
