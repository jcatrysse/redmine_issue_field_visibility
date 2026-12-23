# frozen_string_literal: true

module RedmineIssueFieldVisibility
  module Patches
    # Quoting an issue answers with its description and the diff of a change
    # with the old and the new value: both are refused where the field is hidden
    # for the user. Quoting a note stays possible.
    module JournalsControllerPatch
      private

      def authorize_hidden_core_field
        issue, field =
          if action_name == 'diff'
            [@journal.issue, diff_core_field]
          else
            [@issue, ('description' if params[:journal_id].blank?)]
          end
        render_403 if issue && field && issue.hidden_core_field?(field)
      end

      # The field of the change that JournalsController#diff shows.
      def diff_core_field
        return 'description' if params[:detail_id].blank?

        detail = @journal.details.find_by_id(params[:detail_id])
        detail.prop_key if detail && detail.property == 'attr'
      end
    end
  end
end

JournalsController.include(RedmineIssueFieldVisibility::Patches::JournalsControllerPatch)
JournalsController.before_action :authorize_hidden_core_field, only: [:new, :diff]
