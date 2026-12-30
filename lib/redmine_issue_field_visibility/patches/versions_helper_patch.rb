# frozen_string_literal: true

module RedmineIssueFieldVisibility
  module Patches
    # Prepended, see ApplicationControllerPatch.
    module VersionsHelperPatch
      # "Issues by" on the version page leaves out the issues whose field it
      # counts by is hidden. Redmine shows it for a version with issues.
      def render_issue_status_by(version, criteria)
        return if version_without_hidden_issues(version, :fixed_issues, 'fixed_version_id').fixed_issues.empty?

        field = "#{criteria}_id"
        return super unless RedmineIssueFieldVisibility::HIDEABLE_CORE_FIELDS.include?(field)

        super(version_without_hidden_issues(version, :visible_fixed_issues, field), criteria)
      end

      # Text export
      def version_to_text(version)
        super(version_without_hidden_issues(version, :fixed_issues, 'fixed_version_id'))
      end

      private

      # A copy for display only, if there is anything to leave out.
      def version_without_hidden_issues(version, reader, field)
        issues = version.public_send(reader)
        shown = RedmineIssueFieldVisibility.without_hidden_issues(issues, field)
        return version if shown.equal?(issues)

        version.clone.tap { |copy| copy.define_singleton_method(reader) { shown } }
      end
    end
  end
end

VersionsHelper.prepend(RedmineIssueFieldVisibility::Patches::VersionsHelperPatch)
