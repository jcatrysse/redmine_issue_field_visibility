# frozen_string_literal: true

module RedmineIssueFieldVisibility
  module Patches
    # Prepended, see ApplicationControllerPatch.
    module VersionsControllerPatch
      # The roadmap and the version page list the issues of a version, with
      # their assignee and priority.
      def render_to_body(*args)
        leave_out_hidden_versions if RedmineIssueFieldVisibility.visibility_by_project_condition('fixed_version_id')
        RedmineIssueFieldVisibility.hide_values { super }
      end

      private

      def leave_out_hidden_versions
        shown = ->(issues) { issues.reject { |issue| issue.hidden_core_field?('fixed_version_id') } }
        @issues = shown.call(@issues) if @issues
        return unless @issues_by_version

        # Redmine lists a version of another project only with issues to show.
        @issues_by_version = @issues_by_version.transform_values(&shown)
        project_ids = @with_subprojects ? @project.self_and_descendants.pluck(:id) : [@project.id]
        @versions.reject! { |version| project_ids.exclude?(version.project_id) && @issues_by_version[version].blank? }
      end
    end
  end
end

VersionsController.prepend(RedmineIssueFieldVisibility::Patches::VersionsControllerPatch)
