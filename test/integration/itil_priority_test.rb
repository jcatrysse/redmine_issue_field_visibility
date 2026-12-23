# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# redmine_itil_priority derives the priority from impact and urgency.
if Redmine::Plugin.installed?(:redmine_itil_priority)
  # User 2 has role 1 in project 1, where the priority is hidden, and role 2 in
  # project 2, where it is not.
  class RedmineIssueFieldVisibilityItilPriorityTest < Redmine::IntegrationTest
    fixtures :projects, :users, :email_addresses, :roles, :members, :member_roles,
             :issues, :issue_statuses, :trackers, :projects_trackers, :enabled_modules,
             :enumerations, :journals, :journal_details, :workflows

    setup do
      Setting.clear_cache
      Issue.where.not(id: [1, 4]).delete_all
      Issue.where(id: [1, 4]).update_all(priority_id: 7, impact_id: 3, urgency_id: 2, status_id: 1)
      [1, 2].each { |id| Project.find(id).enable_module!(:itil_priority) }
      User.current = User.find(2)
    end

    def with_hidden(*fields, &)
      hidden = { 'hiddenfields' => { '1' => fields.index_with('1') } }
      with_settings(plugin_redmine_issue_field_visibility: hidden, rest_api_enabled: '1', &)
    end

    def found(field, operator, *values)
      query = IssueQuery.new(name: '_')
      query.filters = {}
      query.add_filter(field, operator, values)
      query.issue_ids.sort
    end

    test "impact and urgency are hidden with the priority" do
      %w(impact_id urgency_id).each do |field|
        with_hidden { assert_not Issue.find(1).hidden_core_field?(field) }
        with_hidden('due_date') { assert_not Issue.find(1).hidden_core_field?(field) }
        with_hidden 'priority_id' do
          assert Issue.find(1).hidden_core_field?(field)
          assert_not Issue.find(4).hidden_core_field?(field)
          assert_not Issue.find(1).safe_attribute?(field)
          assert Issue.find(4).safe_attribute?(field)
        end
      end
    end

    test "the project list offers no column and filter for impact and urgency" do
      [[1, false], [2, true]].each do |project_id, offered|
        with_hidden 'priority_id' do
          query = IssueQuery.new(name: '_', project: Project.find(project_id))
          %w(impact_id urgency_id).each do |field|
            assert_equal offered, query.available_filters.key?(field), field
            assert_equal offered, query.available_columns.map { |column| column.name.to_s }.include?(field), field
          end
        end
      end
    end

    test "a filter, a group and a sort do not tell impact and urgency" do
      with_hidden { assert_equal [1, 4], found('impact_id', '=', '3') }

      with_hidden 'priority_id' do
        assert_equal [4], found('impact_id', '=', '3')
        assert_equal [4], found('urgency_id', '>=', '1')
        assert_equal [4], found('impact_id', '*', '')
        assert_equal [1], found('impact_id', '!', '3')

        query = IssueQuery.new(name: '_', group_by: 'impact_id')
        assert_equal [4], query.issue_ids
        assert_equal 1, query.result_count_by_group.values.sum

        Issue.where(id: 1).update_all(impact_id: 1)
        orders = [1, 3].map do |impact|
          Issue.where(id: 1).update_all(impact_id: impact)
          IssueQuery.new(name: '_', sort_criteria: [%w(impact_id asc), %w(id asc)]).issue_ids
        end
        assert_equal orders.first, orders.last
      end
    end

    test "the lists, the API and the history leave out impact and urgency" do
      journal = Journal.create!(journalized: Issue.find(1), user_id: 1)
      journal.details.create!(property: 'attr', prop_key: 'impact_id', old_value: '1', value: '3')
      csv = '/issues.csv?set_filter=1&c[]=id&c[]=impact_id&c[]=urgency_id&sort=id&encoding=UTF-8'

      with_hidden do
        get csv, headers: credentials('jsmith')
        assert_equal %w(1,Important\ impact,Normal 4,Important\ impact,Normal), response.body.lines[1..].map(&:chomp)
        get '/issues/1.json?include=journals', headers: credentials('jsmith')
        assert_equal [3, 2], response.parsed_body['issue'].values_at('impact_id', 'urgency_id')
        assert_includes response.body, '"name":"impact_id"'
      end

      with_hidden 'priority_id' do
        get csv, headers: credentials('jsmith')
        assert_equal ['1,,', '4,Important impact,Normal'], response.body.lines[1..].map(&:chomp)
        get '/issues/1.json?include=journals', headers: credentials('jsmith')
        assert_equal [nil, nil, nil], response.parsed_body['issue'].values_at('priority', 'impact_id', 'urgency_id')
        assert_not_includes response.body, '"name":"impact_id"'
        get '/issues/4.json', headers: credentials('jsmith')
        assert_equal [3, 2], response.parsed_body['issue'].values_at('impact_id', 'urgency_id')
      end
    end

    test "the issue form does not show or change impact and urgency" do
      log_user('jsmith', 'jsmith')
      with_hidden 'priority_id' do
        get '/issues/1'
        assert_response :success
        assert_select 'select#issue_impact_id, select#issue_urgency_id', 0
        assert_select '#issue_impact_id[data-value="3"]', 0
        assert_select '#itil_priority_field[data-current-priority="7"]', 0

        put '/issues/1', params: { issue: { impact_id: '1', urgency_id: '1', subject: 'Changed' } }
        issue = Issue.find(1)
        assert_equal ['Changed', 3, 2, 7], [issue.subject, issue.impact_id, issue.urgency_id, issue.priority_id]
      end
    end
  end
end
