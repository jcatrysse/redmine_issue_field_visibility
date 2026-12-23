# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)
require 'csv'

# User 2 has role 1 in project 1, where the fields are hidden, and role 2 in
# project 2, where they are not.
class RedmineIssueFieldVisibilityTimeEntriesTest < Redmine::ControllerTest
  fixtures :projects, :users, :email_addresses, :roles, :members, :member_roles,
           :issues, :issue_statuses, :versions, :trackers, :projects_trackers,
           :issue_categories, :enabled_modules, :enumerations, :custom_fields,
           :custom_values, :custom_fields_projects, :custom_fields_trackers, :time_entries

  tests TimelogController

  setup do
    Setting.clear_cache
    TimeEntry.delete_all
    EnabledModule.create!(project_id: 2, name: 'time_tracking')
    category = IssueCategory.create!(project_id: 2, name: 'Visible category')
    version = Version.create!(project_id: 2, name: 'Visible version')
    Issue.find(1).update_columns(category_id: 1, fixed_version_id: 3)
    Issue.find(4).update_columns(category_id: category.id, fixed_version_id: version.id)
    @hidden_entry = TimeEntry.generate!(issue: Issue.find(1), hours: 2, spent_on: '2031-05-17')
    @visible_entry = TimeEntry.generate!(issue: Issue.find(4), hours: 5, spent_on: '2031-05-17')
    @without_issue = TimeEntry.generate!(project: Project.find(1), issue: nil, hours: 1, spent_on: '2031-05-17')
    User.current = nil
    @request.session[:user_id] = 2
  end

  def with_hidden_fields(fields = %w(category_id fixed_version_id), roles = %w(1), &)
    hidden = { 'hiddenfields' => roles.index_with { fields.index_with { '1' } } }
    with_settings(plugin_redmine_issue_field_visibility: hidden, timespan_format: 'decimal', default_language: 'en', &)
  end

  def list_params(extra = {})
    { set_filter: 1, c: %w(project issue issue.category issue.fixed_version hours) }.merge(extra)
  end

  def csv_rows
    assert_response :success
    CSV.parse(response.body, headers: true)
  end

  # category and version by the hours of the entry
  def csv_values
    get :index, params: list_params(format: 'csv')
    csv_rows.to_h { |row| [row['Hours'], [row['Category'], row['Target version']].map(&:presence)] }
  end

  def cells(entry)
    css_select("#time-entry-#{entry.id} td.issue-category, #time-entry-#{entry.id} td.issue-fixed_version").map { |td| td.text.strip }
  end

  def test_list_should_leave_out_the_fields_hidden_in_the_project_of_the_issue
    with_hidden_fields([]) do
      get :index, params: list_params
      assert_equal ['Printing', 'eCookbook - 2.0'], cells(@hidden_entry)
    end

    with_hidden_fields do
      get :index, params: list_params
      assert_response :success
      assert_equal ['', ''], cells(@hidden_entry)
      assert_equal ['Visible category', 'OnlineStore - Visible version'], cells(@visible_entry)
      assert_equal ['', ''], cells(@without_issue)
      assert_select "#time-entry-#{@hidden_entry.id} td.issue", text: /Cannot print recipes/
    end
  end

  def test_csv_should_leave_out_the_fields_hidden_in_the_project_of_the_issue
    with_hidden_fields([]) do
      assert_equal ['Printing', '2.0'], csv_values['2.00']
    end

    with_hidden_fields do
      assert_equal({ '2.00' => [nil, nil], '5.00' => ['Visible category', 'Visible version'], '1.00' => [nil, nil] },
                   csv_values)
    end
  end

  def test_columns_and_filters_should_not_be_offered_where_the_fields_are_hidden
    with_hidden_fields do
      query = TimeEntryQuery.new(project: Project.find(1))
      User.current = User.find(2)
      names = query.available_columns.map(&:name)
      assert_empty names & [:'issue.category', :'issue.fixed_version']
      assert_includes names, :'issue.status'
      assert_empty query.available_filters.keys & %w(issue.category_id issue.fixed_version_id)
      assert_includes query.available_filters.keys, 'issue.status_id'

      query = TimeEntryQuery.new(project: Project.find(2))
      assert_equal [:'issue.category', :'issue.fixed_version'], query.available_columns.map(&:name) & [:'issue.category', :'issue.fixed_version']
      assert_equal %w(issue.category_id issue.fixed_version_id),
                   (query.available_filters.keys & %w(issue.category_id issue.fixed_version_id)).sort
    end
  end

  def test_list_should_not_look_up_roles_per_row
    with_hidden_fields do
      %w(html csv).each do |format|
        sizes = [0, 0, 10].map do |extra|
          extra.times { |i| TimeEntry.generate!(issue: Issue.find(i.even? ? 1 : 4), hours: 1) }
          queries = []
          counter = ->(*, payload) { queries << payload[:sql] if /\b(members|member_roles|roles|settings|projects)\b/.match?(payload[:sql]) }
          ActiveSupport::Notifications.subscribed(counter, 'sql.active_record') do
            get :index, params: list_params(format: format)
          end
          assert_response :success
          queries.size
        end
        # the first request warms the caches
        assert_equal sizes[1], sizes[2], format
      end
    end
  end

  def report(criteria, project_id = nil)
    get :report, params: { format: 'csv', project_id: project_id, columns: 'year', criteria: criteria }.compact
    csv_rows.map { |row| row.fields.map(&:to_s) }
  end

  def test_report_should_count_time_of_a_hidden_field_as_time_without_a_value
    with_hidden_fields([]) do
      assert_includes report(%w(category)), %w(Printing 2.00 2.00)
      assert_includes report(%w(version)), %w(2.0 2.00 2.00)
    end

    with_hidden_fields do
      assert_equal [['Visible category', '5.00', '5.00'], ['[none]', '3.00', '3.00'], ['Total time', '8.00', '8.00']],
                   report(%w(category)).sort_by { |row| -row[1].to_f }.rotate
      assert_equal [['', 'Visible version', '5.00', '5.00'], ['', '[none]', '3.00', '3.00']],
                   report(%w(category version)).select { |row| row[0].empty? }.sort_by { |row| -row[2].to_f }
    end
  end

  def test_report_should_not_offer_criteria_where_the_fields_are_hidden
    with_hidden_fields do
      get :report, params: { project_id: 1, columns: 'year', criteria: %w(category) }
      assert_response :success
      assert_select '#criterias option[value=category], #criterias option[value=version]', 0
      assert_select '#criterias option[value=status]'
      assert_not_includes response.body, 'Printing'

      get :report, params: { project_id: 2, columns: 'year', criteria: %w(category) }
      assert_select '#criterias option[value=version]'
      assert_select 'td.name', text: 'Visible category'
    end
  end
end
