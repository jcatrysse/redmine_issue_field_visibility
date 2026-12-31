# frozen_string_literal: true

module RedmineIssueFieldVisibility
  module Patches
    # redmine_agile has its own queries, board and charts next to the issue
    # list. Applied when that plugin is installed, once all plugins are loaded;
    # a class its edition does not have is skipped.
    module AgilePatch
      # The other queries of the plugin inherit from AgileQuery.
      module Query
        include IssueQueryPatch

        def sql_for_version_status_field(field, operator, value)
          RedmineIssueFieldVisibility.limit_filter(super, operator, 'fixed_version_id')
        end

        def available_totalable_columns
          columns = super
          hidden_core_fields.include?('estimated_hours') ? columns.reject { |column| column.name == :hours } : columns
        end

        def total_for(column, scope = issues)
          in_hours = column.name == :hours || ([:percent_done, :velocity].include?(column.name) && chart_unit == 'hours')
          super(column, in_hours ? RedmineIssueFieldVisibility.without_hidden_issues(scope, 'estimated_hours') : scope)
        end

        def issue_count_by_estimated_hours
          @issue_count_by_estimated_hours ||=
            RedmineIssueFieldVisibility.without_hidden_issues(issue_scope, 'estimated_hours').
              group("#{Issue.table_name}.status_id").sum(:estimated_hours)
        end

        private

        def filtered_field(filter)
          filter == 'version_status' ? 'fixed_version_id' : super
        end
      end

      # The planning queries define their columns themselves.
      module PlanningQuery
        def available_columns
          @available_columns ||= super.delete_if do |column|
            hidden_core_fields.include?(column.name.to_s) || hidden_core_fields.include?("#{column.name}_id")
          end
        end
      end

      # The version planning groups the issues by their target version.
      module VersionsQuery
        def version_issues(*args)
          RedmineIssueFieldVisibility.without_hidden_issues(super, 'fixed_version_id')
        end

        def no_version_issues(*args)
          RedmineIssueFieldVisibility.without_hidden_issues(super, 'fixed_version_id')
        end
      end

      # The cards, the tooltip and the other issue data of these pages.
      module Rendering
        def render_to_body(*args)
          RedmineIssueFieldVisibility.hide_values { super }
        end
      end

      # A hidden priority gives a card no colour.
      module BoardsHelper
        def agile_color_class(issue, options = {})
          by_priority =
            if options[:color_base]
              options[:color_base] == AgileColor::COLOR_GROUPS[:priority]
            else
              RedmineAgile.priority_colors?
            end
          super unless by_priority && issue.priority.nil?
        end
      end

      module ChartsController
        private

        def render_data(options = {})
          if @version
            @issues = RedmineIssueFieldVisibility.without_hidden_issues(@issues, 'fixed_version_id')
            options = options.merge(shown_version_dates)
          end
          @issues = RedmineIssueFieldVisibility.without_hidden_issues(@issues, 'estimated_hours') if options[:chart_unit] == 'hours'
          super
        end

        # The period of a version chart follows from the dates of its issues.
        def shown_version_dates
          fields = %w(start_date due_date).select { |field| RedmineIssueFieldVisibility.visibility_by_project_condition(field) }
          return {} if fields.empty?

          start_date = RedmineIssueFieldVisibility.without_hidden_issues(@issues, 'start_date').minimum(:start_date)
          due_date = RedmineIssueFieldVisibility.without_hidden_issues(@issues, 'due_date').maximum(:due_date)
          updated_on = @issues.maximum(:updated_on)
          { date_from: start_date || @issues.minimum(:created_on)&.to_date,
            date_to: [@version.due_date, due_date, updated_on].compact.max,
            due_date: @version.due_date || due_date || updated_on }
        end
      end

      module SprintsController
        # Sums the estimated time of the issues in the action.
        def show
          RedmineIssueFieldVisibility.hide_values { super }
        end
      end

      module JournalDetailsController
        private

        def authorize_assignee
          render_403 if @issue.hidden_core_field?('assigned_to_id')
        end
      end

      module StatusesCollector
        private

        def detail_object(detail, assignee_id, *)
          super(detail, (assignee_id unless @issue.hidden_core_field?('assigned_to_id')), *)
        end
      end

      PATCHES = {
        'AgileQuery' => [Query],
        'AgileVersionsQuery' => [PlanningQuery, VersionsQuery],
        'AgileSprintsQuery' => [PlanningQuery],
        'AgileStatusesCollector' => [StatusesCollector],
        'AgileBoardsHelper' => [BoardsHelper],
        'AgileBoardsController' => [Rendering],
        'AgileVersionsController' => [Rendering],
        'AgileChartsController' => [Rendering, ChartsController],
        'AgileSprintsController' => [SprintsController],
        'AgileJournalDetailsController' => [Rendering, JournalDetailsController]
      }.freeze

      def self.apply
        PATCHES.each do |name, patches|
          base = name.safe_constantize
          patches.each { |patch| base.prepend(patch) } if base
        end
        return unless defined?(AgileJournalDetailsController)

        AgileJournalDetailsController.before_action :authorize_assignee, only: :assignee
      end
    end
  end
end
