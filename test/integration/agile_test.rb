# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

if Redmine::Plugin.installed?(:redmine_agile)
  # User 2 has role 1 in project 1, where the fields are hidden, and role 2 in
  # project 2, where they are not.
  class RedmineIssueFieldVisibilityAgileTest < Redmine::IntegrationTest
    fixtures :projects, :users, :email_addresses, :roles, :members, :member_roles,
             :issues, :issue_statuses, :trackers, :projects_trackers, :enabled_modules,
             :enumerations, :journals, :journal_details, :workflows, :versions, :issue_categories

    FIELDS = RedmineIssueFieldVisibility::HIDEABLE_CORE_FIELDS
    COLUMNS = %w(assigned_to category fixed_version start_date due_date estimated_hours description priority).freeze
    VALUES = ['Dave Lopper', 'Printing', '1.0', '05/17/2031', '06/18/2031', '12.5', 'Zeppelin', 'Urgent'].freeze

    setup do
      Setting.clear_cache
      [1, 2].each { |id| [:agile, :agile_backlog].each { |name| Project.find(id).enable_module!(name) } }
      Role.where(id: [1, 2]).each do |role|
        role.add_permission!(:view_agile_queries, :view_agile_charts, :view_backlog, :manage_backlog, :view_time_entries)
      end
      Issue.where.not(id: [1, 4]).delete_all
      # the fixtures of redmine_agile stay in the database after its own tests
      [AgileSprint, AgileData, AgileQuery].each(&:delete_all)
      Version.find(2).update_columns(sharing: 'system', effective_date: nil, status: 'open')
      Issue.where(id: [1, 4]).update_all(
        assigned_to_id: 3, category_id: 1, fixed_version_id: 2, start_date: '2031-05-17', due_date: '2031-06-18',
        estimated_hours: 12.5, description: 'Zeppelin', priority_id: 7, status_id: 1, tracker_id: 1, author_id: 1
      )
      User.current = User.find(2)
    end

    def with_hidden(*fields, &)
      hidden = { 'hiddenfields' => { '1' => fields.index_with('1') } }
      with_settings(plugin_redmine_issue_field_visibility: hidden, rest_api_enabled: '1', &)
    end

    def query(attributes = {})
      AgileQuery.new({ name: '_' }.merge(attributes))
    end

    def cards
      css_select('.issue-card').to_h { |card| [card['data-id'].to_i, card.to_s] }
    end

    def assert_shown(html, message = nil)
      VALUES.each { |value| assert_includes html, value, message }
    end

    def assert_hidden(html, message = nil)
      VALUES.each { |value| assert_not_includes html, value, message }
    end

    test "a filter on a hidden field returns the issue for is not only" do
      {
        'assigned_to_id' => ['assigned_to_id', '3'],
        'assigned_to_role' => ['assigned_to_id', '2'],
        'priority_id' => ['priority_id', '7'],
        'fixed_version_id' => ['fixed_version_id', '2'],
        'version_status' => ['fixed_version_id', 'open'],
        'due_date' => ['due_date', '2031-06-18'],
        'estimated_hours' => ['estimated_hours', '12.5'],
        'description' => ['description', 'zeppelin']
      }.each do |filter, (field, value)|
        operator = filter == 'description' ? '~' : '='
        ids = lambda do |op|
          agile_query = query
          agile_query.filters = {}
          agile_query.add_filter(filter, op, [value])
          agile_query.issues.map(&:id).sort
        end
        with_hidden { assert_includes ids.call(operator), 1, filter }
        with_hidden(field) do
          assert_not_includes ids.call(operator), 1, filter
          assert_includes ids.call('!'), 1, filter if %w(priority_id assigned_to_id version_status).include?(filter)
        end
      end
    end

    test "a project board offers no filter, column, group and total of a hidden field" do
      offered = lambda do |klass, project_id|
        agile_query = klass.new(name: '_', project: Project.find(project_id))
        [agile_query.available_filters.keys & (FIELDS + %w(version_status member_of_group assigned_to_role)),
         agile_query.available_columns.map { |column| column.name.to_s } & COLUMNS,
         agile_query.groupable_columns.map { |column| column.name.to_s } & COLUMNS,
         agile_query.available_totalable_columns.map(&:name) & [:hours]]
      end
      %w(AgileQuery AgileChartsQuery AgileVersionsQuery AgileSprintsQuery).filter_map(&:safe_constantize).each do |klass|
        with_hidden(*FIELDS) do
          assert_equal [[], [], [], []], offered.call(klass, 1), klass.name
          offered.call(klass, 2).each { |names| assert_not_empty names, klass.name }
        end
      end
    end

    test "a planning query looks for the columns of the hidden fields once" do
      %w(AgileVersionsQuery AgileSprintsQuery).filter_map(&:safe_constantize).each do |klass|
        with_hidden(*FIELDS) do
          planning_query = klass.new(name: '_', project: Project.find(1))
          columns = planning_query.available_columns.map(&:name)
          assert_includes columns, :author, klass.name
          assert_empty columns.map(&:to_s) & COLUMNS, klass.name
          looked = 0
          planning_query.define_singleton_method(:hidden_core_fields) { (looked += 1) && super() }
          assert_equal columns, planning_query.available_columns.map(&:name), klass.name
          assert_equal 0, looked, klass.name
        end
      end
    end

    test "the swimlanes, counts and totals leave out the hidden values" do
      totals = lambda do |options = {}|
        agile_query = query({ group_by: 'assigned_to' }.merge(options))
        [agile_query.swimlanes.map(&:id), agile_query.issue_count_by_swimlane, agile_query.issue_board.values.flatten.map(&:id).sort]
      end
      hours = lambda do
        agile_query = query
        [agile_query.total_for(QueryColumn.new(:hours)), agile_query.issue_count_by_estimated_hours.values.sum]
      end
      with_hidden do
        assert_equal [[3], { 3 => 2 }, [1, 4]], totals.call
        assert_equal [25.0, 25.0], hours.call
      end
      with_hidden 'assigned_to_id', 'estimated_hours' do
        assert_equal [[3], { 3 => 1 }, [4]], totals.call
        assert_equal [12.5, 12.5], hours.call
        assert_equal [1, 4], query.issue_board.values.flatten.map(&:id).sort
      end
    end

    test "the cards leave out the hidden values" do
      log_user('jsmith', 'jsmith')
      params = { set_filter: 1, sprints_enabled: 0, c: COLUMNS }
      [{}, { color_base: 'priority' }, { color_base: 'user' }, { color_base: 'spent_time' }].each do |options|
        with_hidden do
          get '/agile/board', params: params.merge(options)
          assert_response :success
          [1, 4].each { |id| assert_shown cards[id], options.to_s }
        end
        with_hidden(*FIELDS) do
          get '/agile/board', params: params.merge(options)
          assert_response :success
          assert_hidden cards[1], options.to_s
          assert_not_includes cards[1], 'border-left'
          assert_shown cards[4], options.to_s
          get '/projects/ecookbook/agile/board', params: params.merge(options)
          assert_response :success
          assert_hidden cards[1], options.to_s
        end
      end
    end

    test "a moved card and the tooltip leave out the hidden values" do
      Issue.where(id: 4).update_all(estimated_hours: 3)
      log_user('jsmith', 'jsmith')
      with_hidden(*FIELDS) do
        get '/agile/board', params: { set_filter: 1, sprints_enabled: 0, c: COLUMNS }
        put '/agile/board', params: { id: 1, issue: { status_id: 2 } }, xhr: true
        assert_response :success
        assert_equal 2, Issue.find(1).status_id
        assert_equal [3, 7, 'Zeppelin'], Issue.find(1).attributes.values_at('assigned_to_id', 'priority_id', 'description')
        assert_hidden response.body
        get '/agile/issue_tooltip', params: { id: 1 }
        assert_response :success
        assert_hidden response.body
      end
    end

    test "the assignee history is refused and the status history leaves out the assignee" do
      log_user('jsmith', 'jsmith')
      with_hidden do
        get '/issues/1/assignee'
        assert_includes response.body, 'Dave Lopper'
        get '/issues/1/status'
        assert_includes response.body, 'Dave Lopper'
      end
      with_hidden 'assigned_to_id', 'estimated_hours' do
        get '/issues/1/assignee'
        assert_response :forbidden
        ['/issues/1/status', '/issues/1/status.csv', '/issues/1/done_ratio'].each do |path|
          get path
          assert_response :success
          assert_not_includes response.body, 'Dave Lopper'
        end
        assert_select '#content td', text: '0.00'
        get '/issues/4/assignee'
        assert_includes response.body, 'Dave Lopper'
      end
    end

    test "the version planning leaves out the issues whose version is hidden" do
      log_user('jsmith', 'jsmith')
      { nil => [], 2 => [1] }.each do |version_id, shown|
        path = '/projects/ecookbook/agile_versions/load_more'
        with_hidden do
          get path, params: { version_id: version_id, set_filter: 1 }, xhr: true
          assert_response :success
          assert_equal shown, response.body.scan(/data-id=\\?"(\d+)/).flatten.map(&:to_i).uniq
        end
        with_hidden 'fixed_version_id' do
          get path, params: { version_id: version_id, set_filter: 1 }, xhr: true
          assert_response :success
          assert_empty response.body.scan(/data-id=\\?"(\d+)/)
        end
      end
      Issue.where(id: 1).update_all(fixed_version_id: nil)
      project_query = lambda do
        User.current = User.find(2)
        AgileVersionsQuery.new(name: '_', project: Project.find(1)).no_version_issues.map(&:id)
      end
      with_hidden { assert_equal [1], project_query.call }
      with_hidden('fixed_version_id') { assert_empty project_query.call }
    end

    test "a chart in hours counts only the shown estimated time" do
      Issue.where(id: [1, 4]).update_all(created_on: 2.days.ago)
      Issue.where(id: 4).update_all(estimated_hours: 3)
      log_user('jsmith', 'jsmith')
      top = lambda do |chart, unit|
        get '/agile/charts/render_chart', params: {
          set_filter: 1, chart: chart, chart_unit: unit,
          f: ['chart_period'], op: { chart_period: '><' }, v: { chart_period: [10.days.ago.to_date.to_s, Date.today.to_s] }
        }
        assert_response :success
        response.parsed_body['datasets'].flat_map { |dataset| dataset['data'] }.max
      end
      with_hidden { assert_equal 15.5, top.call('burnup_chart', 'hours') }
      with_hidden 'estimated_hours' do
        assert_equal 3.0, top.call('burnup_chart', 'hours')
        assert_equal 2, top.call('burnup_chart', 'issues')
      end
    end

    test "a version chart does not count by a hidden version or run to a hidden date" do
      Issue.where(id: [1, 4]).update_all(created_on: 3.days.ago, updated_on: 1.day.ago, start_date: 40.days.ago.to_date, due_date: 40.days.from_now.to_date)
      log_user('jsmith', 'jsmith')
      chart = lambda do
        get '/agile/charts/render_chart', params: { version_id: 2, project_id: 'ecookbook', chart: 'burndown_chart', chart_unit: 'issues' }
        assert_response :success
        response.parsed_body
      end
      size = ->(data) { data['labels'].size }
      top = ->(data) { data['datasets'].first['data'].max }
      Issue.where(id: 4).update_all(fixed_version_id: nil)
      with_hidden do
        assert_operator size.call(chart.call), :>, 10
        assert_equal 1, top.call(chart.call)
      end
      with_hidden('start_date', 'due_date') { assert_operator size.call(chart.call), :<, 10 }
      # a hidden version answers as one without issues, which has no period of its own
      Version.find(2).update_columns(effective_date: 10.days.from_now.to_date)
      with_hidden('fixed_version_id') { assert_equal 0, top.call(chart.call) }
    end

    test "the sprint API leaves out the hidden estimated time" do
      sprint = AgileSprint.create!(name: 'Sprint', project_id: 1, start_date: Date.today, end_date: Date.today + 7, status: AgileSprint::ACTIVE)
      Issue.find(1).agile_data.update!(agile_sprint_id: sprint.id)
      api = lambda do
        get "/projects/1/agile_sprints/#{sprint.id}.json?include=issues", headers: credentials('jsmith')
        assert_response :success
        data = response.parsed_body['agile_sprint']
        [data['estimated_hours'].to_f, data['issues'].first['estimated_hours']]
      end
      with_hidden { assert_equal [12.5, 12.5], api.call }
      with_hidden('estimated_hours') { assert_equal [0.0, nil], api.call }
    end

    # From version 2.0 on
    if 'RedmineAgile::IssueTimeline'.safe_constantize
      def sprint_with_both_issues
        sprint = AgileSprint.create!(name: 'Sprint', project_id: 1, sharing: 4, start_date: 9.days.ago.to_date, end_date: 5.days.from_now.to_date,
                                     status: AgileSprint::ACTIVE)
        Issue.where(id: [1, 4]).update_all(created_on: 12.days.ago, done_ratio: 0)
        Journal.where(journalized_type: 'Issue', journalized_id: [1, 4]).delete_all
        [1, 4].each { |id| Issue.find(id).agile_data.update!(agile_sprint_id: sprint.id) }
        sprint
      end

      def change_as_admin(id, attributes)
        # the category is one of project 1
        Issue.where(id: 4).update_all(category_id: nil)
        issue = Issue.find(id)
        issue.init_journal(User.find(1))
        issue.update!(attributes)
      end

      test "the timeline leaves out the hidden fields" do
        Journal.where(journalized_type: 'Issue', journalized_id: [1, 4]).delete_all
        [1, 4].each { |id| change_as_admin(id, assigned_to_id: 2, estimated_hours: 3, priority_id: 4) }
        fields = { status_id: 'all', assigned_to_id: 'all', estimated_hours: 'all', priority_id: 'all' }
        timeline = lambda do |options = {}|
          get '/agile/issues_timeline.json', params: { issue_ids: [1, 4], fields: fields }.merge(options), headers: credentials('jsmith')
          assert_response :success
          response.parsed_body['issues_timeline']['issues'].index_by { |issue| issue['id'] }
        end
        with_hidden do
          assert_equal 1, timeline.call[1]['events'].size
          assert_equal 3.0, timeline.call[1]['final']['estimated_hours']
          assert_includes timeline.call(mode: 'durations')[1]['by_assignee'].pluck('id'), 3
          assert_equal [1, 1], timeline.call(count_only: 1).values_at(1, 4).pluck('events')
        end
        with_hidden 'assigned_to_id', 'estimated_hours', 'priority_id' do
          issues = timeline.call
          assert_empty issues[1]['events']
          [issues[1]['initial'], issues[1]['final']].each do |state|
            assert_equal [1, nil, nil, nil], state.values_at('status_id', 'assigned_to', 'estimated_hours', 'priority_id')
          end
          assert_equal 1, issues[4]['events'].size
          assert_equal 3.0, issues[4]['final']['estimated_hours']
          assert_equal [nil], timeline.call(mode: 'durations')[1]['by_assignee'].pluck('id')
          assert_equal [0, 1], timeline.call(count_only: 1).values_at(1, 4).pluck('events')
        end
      end

      test "the timeline follows the user it is made for" do
        change_as_admin(1, assigned_to_id: 2)
        User.current = User.find(1)
        final = -> { RedmineAgile::IssueTimeline.new(user: User.find(2), issue_ids: [1]).call[:issues].first[:final][:assigned_to] }
        with_hidden { assert_equal 2, final.call[:id] }
        with_hidden('assigned_to_id') { assert_nil final.call }
      end

      test "the sprint page leaves out the hidden values" do
        sprint = sprint_with_both_issues
        [1, 4].each { |id| change_as_admin(id, estimated_hours: 7 + id) }
        log_user('jsmith', 'jsmith')
        page = lambda do |options = {}|
          get "/projects/ecookbook/agile_sprints/#{sprint.id}", params: options
          assert_response :success
        end
        with_hidden do
          page.call(status_by: 'assigned_to')
          assert_select 'table.related-issues td.assigned_to [title*="Dave Lopper"]', 2
          assert_select 'fieldset.time-tracking td.total-hours', text: /\A19:00/
          assert_select '#sprint_history .sprint-history-list li', text: /Estimated time/, count: 2
          assert_select '#status_by td a', text: 'Dave Lopper'
          assert_select '#status_by .progress', 1
          assert_select '#status_by', text: %r{0/2}
          page.call(state_unit: 'hours')
          assert_select '#sprint_result td.total-hours', text: /\A25:00/
        end
        with_hidden 'assigned_to_id', 'estimated_hours' do
          page.call(status_by: 'assigned_to')
          assert_select 'table.related-issues td.assigned_to [title*="Dave Lopper"]', 1
          assert_select 'fieldset.time-tracking td.total-hours', text: /\A11:00/
          assert_select '#sprint_history .sprint-history-list li', text: /Estimated time/, count: 1
          assert_select '#status_by', text: %r{0/1}
          page.call(state_unit: 'hours')
          assert_select '#sprint_result td.total-hours', text: /25:00/, count: 0
          assert_select '#sprint_result td.total-hours', text: /\A12:30/
        end
      end

      test "the sprint charts in hours count only the shown estimated time" do
        sprint = sprint_with_both_issues
        Issue.where(id: 4).update_all(estimated_hours: 3)
        log_user('jsmith', 'jsmith')
        top = lambda do |options|
          get '/agile/charts/render_chart', params: { project_id: 'ecookbook', chart_unit: 'hours' }.merge(options)
          assert_response :success
          response.parsed_body['datasets'].flat_map { |dataset| dataset['values'] || dataset['data'] }.flatten.compact.max
        end
        charts = {
          { chart: 'burndown_chart', sprint_id: sprint.id } => [15.5, 3.0],
          { chart: 'sprints_velocity', set_filter: 1 } => [15.5, 3.0],
          { chart: 'scope_burndown', set_filter: 1, project_id: nil } => [15.5, 3.0]
        }
        charts.each do |options, (all, shown)|
          with_hidden { assert_equal all, top.call(options), options.to_s }
          with_hidden('estimated_hours') { assert_equal shown, top.call(options), options.to_s }
        end
      end

      NOTE = 'The hours are incomplete: the estimated time of some issues is hidden from you.'

      def units
        css_select('#chart_unit option, #sprint_state_unit option').pluck('value').tally
      end

      # The user sees the estimated time in the subprojects, as a non member.
      def only_the_project_itself
        Project.find(1).descendants.update_all(status: Project::STATUS_ARCHIVED)
      end

      test "hours are no unit to choose for who sees no estimated time in the project" do
        only_the_project_itself
        sprint = sprint_with_both_issues
        Issue.where(id: 4).update_all(project_id: 1)
        Version.find(2).update_columns(project_id: 1)
        log_user('jsmith', 'jsmith')
        saved = AgileChartsQuery.create!(name: 'Saved', project_id: 1, user_id: 2, chart: 'burndown_chart', chart_unit: 'hours')
        board = { set_filter: 1, sprint_id: sprint.id, sprints_enabled: 1, chart_unit: 'hours', default_chart: 'burndown_chart' }
        pages = {
          "/projects/ecookbook/agile_sprints/#{sprint.id}" => { chart_unit: 'hours', state_unit: 'hours' },
          '/projects/ecookbook/agile/charts' => { set_filter: 1, chart: 'velocity_chart', chart_unit: 'hours' },
          "/projects/ecookbook/agile/charts?query_id=#{saved.id}" => {},
          '/projects/ecookbook/agile/board' => board,
          '/versions/2' => { chart: 'burndown_chart', chart_unit: 'hours' }
        }
        pages.each do |path, options|
          with_hidden do
            get path, params: options
            assert_response :success
            assert_includes units.keys, 'hours', path
          end
          with_hidden 'estimated_hours' do
            get path, params: options
            assert_response :success
            assert_includes units.keys, 'issues', path
            assert_not_includes units.keys, 'hours', path
            assert_select '#sprint_result td.total-hours', text: '2' if path.include?('agile_sprints')
          end
        end
      end

      test "the issues of a sprint or version decide whether hours are a unit, not the project of the page" do
        sprint = sprint_with_both_issues
        sprint.update_columns(project_id: 2)
        Issue.where(id: 4).update_all(project_id: 1)
        Version.find(2).update_columns(project_id: 2)
        log_user('jsmith', 'jsmith')
        ["/projects/2/agile_sprints/#{sprint.id}", '/versions/2'].each do |path|
          { [] => true, ['estimated_hours'] => false }.each do |fields, offered|
            with_hidden(*fields) do
              get path, params: { chart: 'burndown_chart' }
              assert_response :success
              assert_equal offered, units.key?('hours'), path
            end
          end
        end
        # without issues it is the project
        [1, 4].each { |id| Issue.find(id).agile_data.update!(agile_sprint_id: nil) }
        sprint.update_columns(project_id: 2, start_date: 9.days.from_now.to_date, end_date: 12.days.from_now.to_date)
        with_hidden('estimated_hours') do
          get '/projects/2/agile/charts', params: { set_filter: 1 }
          assert units.key?('hours')
        end
      end

      test "a chart in hours counts issues for who sees no estimated time in the project" do
        only_the_project_itself
        sprint = sprint_with_both_issues
        Issue.where(id: 4).update_all(project_id: 1, estimated_hours: 3)
        Version.find(2).update_columns(project_id: 1)
        log_user('jsmith', 'jsmith')
        saved = AgileChartsQuery.create!(name: 'Saved', project_id: 1, user_id: 2, chart: 'sprints_velocity', chart_unit: 'hours')
        chart = lambda do |options|
          get '/agile/charts/render_chart', params: { project_id: 'ecookbook', chart_unit: 'hours' }.merge(options)
          assert_response :success
          data = response.parsed_body
          assert_not_includes data['summary_html'], NOTE
          [data['chart_unit'], data['datasets'].flat_map { |dataset| dataset['values'] || dataset['data'] }.flatten.compact.max]
        end
        [{ chart: 'burndown_chart', sprint_id: sprint.id }, { chart: 'sprints_velocity', set_filter: 1 }, { chart: 'scope_burndown', set_filter: 1 },
         { query_id: saved.id, chart_unit: nil }, { version_id: 2, chart: 'burnup_chart' }].each do |options|
          with_hidden { assert_equal ['hours', 15.5], chart.call(options), options.to_s }
          with_hidden('estimated_hours') { assert_equal ['issues', 2], chart.call(options), options.to_s }
        end
      end

      test "the board counts its progress and velocity in issues for who sees no estimated time" do
        only_the_project_itself
        Issue.where(id: 4).update_all(project_id: 1, status_id: 5, estimated_hours: 3)
        totals = lambda do
          agile_query = query(project: Project.find(1), sprints_enabled: '1', chart_unit: 'hours')
          agile_query.options[:chart] = 'burndown_chart'
          [:percent_done, :velocity].map { |name| agile_query.total_for(QueryColumn.new(name), Issue.where(id: [1, 4])).to_f.round(1) }
        end
        with_hidden { assert_equal [19.4, 3.0], totals.call }
        with_hidden('estimated_hours') { assert_equal [50.0, 1.0], totals.call }
      end

      test "a total in hours tells that it is incomplete" do
        sprint = sprint_with_both_issues
        Issue.where(id: 4).update_all(estimated_hours: 3)
        log_user('jsmith', 'jsmith')
        page = "/projects/ecookbook/agile_sprints/#{sprint.id}"
        shows = lambda do |notes, hours|
          get page, params: { state_unit: 'hours' }
          assert_select '#status_by p em.info', text: NOTE, count: notes
          assert_select '#sprint_result th', text: NOTE, count: notes
          assert_select 'fieldset.time-tracking td.total-hours', text: hours
          assert_equal 2, units['hours']
          post "#{page}/status_by.js", params: { status_by: 'assigned_to' }, xhr: true
          assert_equal notes, response.body.scan(NOTE).size
          get '/agile/board', params: { set_filter: 1, sprints_enabled: 0, t: ['hours'] }
          assert_select 'p.query-totals', text: NOTE, count: notes
          [{ chart: 'burndown_chart', sprint_id: sprint.id }, { chart: 'sprints_velocity', set_filter: 1 },
           { chart: 'scope_burndown', set_filter: 1, project_id: nil }, { chart: 'burnup_chart', set_filter: 1, project_id: nil }].each do |options|
            [['hours', notes], ['issues', 0]].each do |unit, count|
              get '/agile/charts/render_chart', params: { project_id: 'ecookbook', chart_unit: unit }.merge(options)
              assert_response :success
              assert_equal count, response.parsed_body['summary_html'].scan(NOTE).size, "#{options} #{unit}"
            end
          end
        end
        with_hidden { shows.call(0, /\A15:30/) }
        with_hidden('estimated_hours') { shows.call(1, /\A3:00/) }
        # nothing of this sprint is hidden
        Issue.where(id: 1).update_all(project_id: 2)
        with_hidden('estimated_hours') { shows.call(0, /\A15:30/) }
      end

      if Redmine::Plugin.installed?(:redmine_view_issue_description)
        test "the hours of a sprint leave out an issue that the user may not open" do
          sprint = sprint_with_both_issues
          Issue.where(id: 4).update_all(estimated_hours: 3)
          Issue.where(id: 1).update_all(assigned_to_id: 3, project_id: 2, estimated_hours: 2)
          Issue.where(id: 4).update_all(assigned_to_id: 2)
          Role.find(2).remove_permission!(:view_issue_description)
          log_user('jsmith', 'jsmith')
          with_hidden 'estimated_hours' do
            get "/projects/ecookbook/agile_sprints/#{sprint.id}"
            assert_response :success
            assert_select 'fieldset.time-tracking td.total-hours', text: /\A3:00/
          end
        end
      end

      test "the list of sprints does not search by a hidden assignee" do
        Issue.where(id: 4).update_all(assigned_to_id: nil)
        sprint = sprint_with_both_issues
        log_user('jsmith', 'jsmith')
        { 'assigned_to_id' => '3', 'member_of_group' => '10' }.each do |filter, value|
          User.find(3).groups << Group.find(10) if filter == 'member_of_group'
          rows = lambda do
            get '/projects/ecookbook/agile_sprints', params: { set_filter: 1, f: [filter], op: { filter => '=' }, v: { filter => [value] } }
            assert_response :success
            css_select("#sprint-#{sprint.id}").size
          end
          with_hidden { assert_equal 1, rows.call, filter }
          with_hidden('assigned_to_id') do
            User.current = User.find(2)
            sql = AgileSprintQuery.new(name: '_', project: Project.find(1)).public_send("sql_for_#{filter}_field", filter, '=', [value])
            assert_equal [], AgileSprint.where(sql).ids, filter
            offered = AgileSprintQuery.new(name: '_', project: Project.find(1)).available_filters
            assert_not offered.key?(filter)
          end
        end
      end
    end
  end
end
