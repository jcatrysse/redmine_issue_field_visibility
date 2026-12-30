# frozen_string_literal: true

module RedmineIssueFieldVisibility
  module Patches
    # Prepended, see ApplicationControllerPatch.
    module UsersControllerPatch
      # The number of assigned issues on the page of a user leaves out the
      # issues whose assignee is hidden.
      def render_to_body(*args)
        if @issue_counts
          assigned = Issue.visible.assigned_to(@user)
          shown = RedmineIssueFieldVisibility.without_hidden_issues(assigned, 'assigned_to_id')
          @issue_counts[:assigned] = { total: shown.count, open: shown.open.count } unless shown.equal?(assigned)
        end
        super
      end
    end
  end
end

UsersController.prepend(RedmineIssueFieldVisibility::Patches::UsersControllerPatch)
