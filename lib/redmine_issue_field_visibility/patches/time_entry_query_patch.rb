# frozen_string_literal: true

require_dependency 'time_entry_query'

module RedmineIssueFieldVisibility
  module Patches
    # Prepended, see ApplicationControllerPatch.
    module TimeEntryQueryPatch
      def initialize_available_filters
        super

        hidden_issue_fields.each do |field|
          delete_available_filter "issue.#{field}"
        end
      end

      def available_columns
        return @available_columns if @available_columns

        hidden = hidden_issue_fields.map { |field| "issue.#{field.delete_suffix('_id')}" }
        @available_columns = super.reject { |column| hidden.include?(column.name.to_s) }
      end

      private

      def hidden_issue_fields
        @hidden_issue_fields ||= RedmineIssueFieldVisibility.hidden_core_fields(User.current, project)
      end
    end
  end
end

TimeEntryQuery.prepend(RedmineIssueFieldVisibility::Patches::TimeEntryQueryPatch)
