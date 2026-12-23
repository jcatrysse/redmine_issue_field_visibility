require_dependency 'queries_helper'

module RedmineIssueFieldVisibility
  module Patches
    # Prepended, see ApplicationControllerPatch.
    module QueriesHelperPatch
      def column_content(column, item)
        return super unless item.is_a?(Issue)
        return if hidden_issue_column?(column, item)
        return super unless column.name == :total_estimated_hours

        RedmineIssueFieldVisibility.hide_values { super }
      end

      # The CSV of the issue list, and of other lists with issue columns, is
      # built outside of the rendering, so each cell is decided here. The total
      # estimated time runs over subtasks, also in projects where it is hidden.
      def csv_content(column, item)
        return super unless item.is_a?(Issue)
        return if hidden_issue_column?(column, item)
        return super unless column.name == :total_estimated_hours

        RedmineIssueFieldVisibility.hide_values { super }
      end

      private

      # Whether the column is hidden for the user in the issue's project,
      # decided once per user, project and column.
      def hidden_issue_column?(column, issue)
        @hidden_issue_columns ||= {}
        key = [User.current.id, issue.project_id, column.name]
        @hidden_issue_columns.fetch(key) do
          @hidden_issue_columns[key] = issue.hidden_core_field?(column.name)
        end
      end
    end
  end
end

QueriesHelper.prepend(RedmineIssueFieldVisibility::Patches::QueriesHelperPatch)
