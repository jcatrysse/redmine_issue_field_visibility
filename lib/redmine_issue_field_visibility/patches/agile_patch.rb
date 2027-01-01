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

        # A query kept in hours counts issues for who sees no estimated time.
        def chart_unit
          unit = super
          return unit unless unit == 'hours'

          @hours_hidden = AgilePatch.hours_hidden?(project) if @hours_hidden.nil?
          @hours_hidden ? 'issues' : unit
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

      # Hides the unit hours if the estimated time is hidden in all the issues that
      # the page is about: those of the sprint or version, or else of the project with
      # its subprojects and sprints.
      def self.hours_hidden?(project, sprint: nil, version: nil)
        return false unless RedmineIssueFieldVisibility.visibility_by_project_condition('estimated_hours')

        issues = version&.visible_fixed_issues
        issues = Issue.visible.where(id: RedmineAgile::HistoricalSprintCandidates.issue_ids(sprint.id)) if sprint
        return hours_hidden_in?(issues) if issues&.exists?
        return false if hours_shown_in_projects?(project)

        !project.respond_to?(:shared_agile_sprints) || hours_hidden_in?(sprint_issues(project.shared_agile_sprints.map(&:id)))
      end

      def self.hours_hidden_in?(issues)
        RedmineIssueFieldVisibility.without_hidden_issues(issues, 'estimated_hours').empty?
      end

      def self.hours_shown_in_projects?(project)
        projects = Project.allowed_to(:view_issues)
        projects = projects.where(id: project.self_and_descendants.ids) if project
        projects.where(RedmineIssueFieldVisibility.visibility_by_project_condition('estimated_hours', User.current, "#{Project.table_name}.id")).exists?
      end

      def self.sprint_issues(sprint_ids)
        Issue.visible.joins(:agile_data).where(AgileData.table_name => { agile_sprint_id: sprint_ids })
      end

      # The issues that the page of a sprint adds up
      def self.sprint_page_issues(sprint)
        issues = sprint.issues.visible
        issues.respond_to?(:agile_openable) ? issues.agile_openable : issues
      end

      # Is the estimated time of a part of the issues hidden?
      def self.hours_incomplete?(issues)
        visible = RedmineIssueFieldVisibility.visibility_by_project_condition('estimated_hours')
        visible.present? && issues.where("NOT (#{visible})").exists?
      end

      # The chart units to choose from, and the note about hours that are left out
      module ChartUnits
        def options_chart_units_for_select(selected = nil, units = RedmineAgile::Charts::Helper::CHART_UNITS.keys)
          units -= ['hours'] if AgilePatch.hours_hidden?(@project, sprint: @agile_sprint || @chart_sprint, version: @version)
          super
        end
      end

      # The units that the pages of the sprints and the charts get as parameters
      module UnitParameters
        private

        def leave_out_hidden_hours
          names = [:chart_unit, :state_unit].select { |name| params[name] == 'hours' }
          return if names.empty? || !AgilePatch.hours_hidden?(@project, sprint: @agile_sprint || @chart_sprint, version: @version)

          names.each { |name| params[name] = 'issues' }
        end
      end

      # A hidden priority gives a card no colour.
      module BoardsHelper
        def agile_render_query_totals(query)
          names = query.totalable_columns.map(&:name)
          in_hours = names.include?(:hours) || (names.intersect?([:percent_done, :velocity]) && query.chart_unit == 'hours')
          return super unless in_hours && AgilePatch.hours_incomplete?(query.issues)

          safe_join([super, content_tag(:p, l(:issue_field_visibility_hours_incomplete), class: 'query-totals')])
        end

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

      # The history of the issues as the timeline and the sprint charts read it: a
      # hidden field has no value and no changes. Returns a copy if there is
      # anything to leave out.
      def self.without_hidden_values(history, user = User.current)
        issues = Issue.where(id: history.state_at_start.keys)
        fields = history.state_at_start.values.first.to_h.keys & RedmineIssueFieldVisibility::HIDEABLE_CORE_FIELDS
        hidden = fields.each_with_object({}) do |field, ids|
          shown = RedmineIssueFieldVisibility.without_hidden_issues(issues, field, user)
          ids[field] = (history.state_at_start.keys - shown.ids).to_set unless shown.equal?(issues)
        end
        return history if hidden.empty?

        hidden_for = ->(id) { hidden.filter_map { |field, ids| field if ids.include?(id) } }
        history.dup.tap do |copy|
          copy.state_at_start = history.state_at_start.to_h { |id, state| [id, state.merge(hidden_for.call(id).index_with(nil))] }
          copy.changes = history.changes.filter_map do |change|
            shown = change.fields.except(*hidden_for.call(change.issue_id))
            change.dup.tap { |shown_change| shown_change.fields = shown } if shown.any?
          end
        end
      end

      module Timeline
        private

        def load_history(*)
          history = super
          history && AgilePatch.without_hidden_values(history, @user)
        end
      end

      # The charts and the state of a sprint count in hours by this history.
      module SprintMembership
        def initialize(data, **)
          super(AgilePatch.without_hidden_values(data), **)
        end
      end

      module SprintHistory
        private

        def issue_details(ids)
          issues = Issue.where(id: ids)
          shown = RedmineIssueFieldVisibility.without_hidden_issues(issues, 'estimated_hours')
          return super if shown.equal?(issues)

          super.where("#{JournalDetail.table_name}.prop_key <> 'estimated_hours' OR #{Journal.table_name}.journalized_id IN (?)", shown.ids)
        end
      end

      # The list of sprints can be filtered by the assignee of their issues.
      module SprintQuery
        def add_available_filter(field, *)
          super unless IssueQueryPatch::FILTERS[field] == 'assigned_to_id' &&
                       RedmineIssueFieldVisibility.hidden_core_fields(User.current, project).include?('assigned_to_id')
        end

        def sql_for_sprint_issues(condition, **)
          visible = RedmineIssueFieldVisibility.visibility_by_project_condition('assigned_to_id')
          super(visible ? "(#{condition}) AND #{visible}" : condition, **)
        end
      end

      # "Issues by" on the sprint page, like VersionsHelperPatch.
      module SprintsHelper
        def render_sprint_issues_by(sprint, criteria)
          note = sprint_hours_note(sprint)
          field = "#{criteria}_id"
          return safe_join([note, super]) unless RedmineIssueFieldVisibility::HIDEABLE_CORE_FIELDS.include?(field)

          shown = RedmineIssueFieldVisibility.without_hidden_issues(sprint.issues, field)
          safe_join([note, super(sprint.clone.tap { |copy| copy.define_singleton_method(:issues) { shown } }, criteria)])
        end

        def sprint_state_rows(result)
          return super unless result.unit == 'hours' && AgilePatch.hours_incomplete?(Issue.where(id: @history_ids))

          # over the width of both columns, the second one is empty
          note = content_tag(:em, l(:issue_field_visibility_hours_incomplete), class: 'info',
                             style: 'font-weight: normal; text-align: start; margin-inline-end: -6em;')
          super << [note, nil]
        end

        private

        # Comes right below the estimated time of the sprint.
        def sprint_hours_note(sprint)
          issues = AgilePatch.sprint_page_issues(sprint)
          return unless AgilePatch.hours_incomplete?(issues)

          shown = RedmineIssueFieldVisibility.without_hidden_issues(issues, 'estimated_hours')
          return unless User.current.allowed_to?(:view_time_entries, @project) || shown.sum(:estimated_hours).positive?

          content_tag(:p, content_tag(:em, l(:issue_field_visibility_hours_incomplete), class: 'info'))
        end
      end

      module ChartsController
        # The note comes with the data of the chart, above it.
        def render(*args)
          data = args.first[:json] if @hours_incomplete && args.first.is_a?(Hash)
          if data.is_a?(Hash) && data.key?(:summary_html)
            note = helpers.tag.p(l(:issue_field_visibility_hours_incomplete), class: 'info', style: 'flex-basis: 100%; margin: 0;')
            data[:summary_html] = helpers.safe_join([data[:summary_html], note])
          end
          super
        end

        private

        def render_data(options = {})
          if @version
            @issues = RedmineIssueFieldVisibility.without_hidden_issues(@issues, 'fixed_version_id')
            options = options.merge(shown_version_dates)
          end
          if options[:chart_unit] == 'hours'
            @hours_incomplete = AgilePatch.hours_incomplete?(chart_issues(options))
            # the charts over sprints have a list of sprints here, see SprintMembership
            @issues = RedmineIssueFieldVisibility.without_hidden_issues(@issues, 'estimated_hours') unless @issues.is_a?(Array)
          end
          super
        end

        # The issues of a chart, also if it is one over sprints
        def chart_issues(options)
          return @issues unless @issues.is_a?(Array)
          return Issue.where(id: @issues.flat_map(&options[:issue_ids])) if options[:issue_ids]

          options[:issues].where(id: RedmineAgile::HistoricalSprintCandidates.issue_ids_by_sprint(@issues.map(&:id)).values.flatten)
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

        private

        def sprint_overview
          super
          issues = AgilePatch.sprint_page_issues(@agile_sprint)
          shown = RedmineIssueFieldVisibility.without_hidden_issues(issues, 'estimated_hours')
          @estimated_hours = shown.sum(:estimated_hours).to_f unless shown.equal?(issues)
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
        'AgileSprintQuery' => [SprintQuery],
        'AgileSprintHistory' => [SprintHistory],
        'RedmineAgile::IssueTimeline' => [Timeline],
        'RedmineAgile::EffectiveSprintMembership' => [SprintMembership],
        'RedmineAgile::Helpers::AgileHelper' => [ChartUnits],
        'AgileBoardsHelper' => [BoardsHelper],
        'AgileSprintsHelper' => [SprintsHelper],
        'AgileBoardsController' => [Rendering],
        'AgileVersionsController' => [Rendering],
        'AgileChartsController' => [Rendering, UnitParameters, ChartsController],
        'AgileSprintsController' => [Rendering, UnitParameters, SprintsController],
        'AgileJournalDetailsController' => [Rendering, JournalDetailsController]
      }.freeze

      def self.apply
        PATCHES.each do |name, patches|
          base = name.safe_constantize
          patches.each { |patch| base.prepend(patch) } if base
        end
        %w(AgileChartsController AgileSprintsController).filter_map(&:safe_constantize).each do |controller|
          controller.before_action :leave_out_hidden_hours
        end
        return unless defined?(AgileJournalDetailsController)

        AgileJournalDetailsController.before_action :authorize_assignee, only: :assignee
      end
    end
  end
end
