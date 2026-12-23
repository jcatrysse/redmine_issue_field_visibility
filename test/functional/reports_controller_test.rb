# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# User 2 has role 1 in project 1 and role 2 in its subproject 5.
class RedmineIssueFieldVisibilityReportsControllerTest < Redmine::ControllerTest
  tests ReportsController

  fixtures :projects, :users, :email_addresses, :roles, :members, :member_roles,
           :issues, :issue_statuses, :trackers, :projects_trackers, :enabled_modules,
           :enumerations, :issue_categories, :versions, :workflows

  FIELDS = {
    'version' => 'fixed_version_id',
    'priority' => 'priority_id',
    'category' => 'category_id',
    'assigned_to' => 'assigned_to_id'
  }.freeze

  setup do
    Setting.clear_cache
    MemberRole.where(member_id: Member.find_by(project_id: 5, user_id: 2).id).update_all(role_id: 2)
    Issue.where(project_id: [1, 3, 4, 5, 6]).delete_all
    [1, 5].each do |project_id|
      Issue.generate!(project_id: project_id, tracker_id: 1, author_id: 2).
        update_columns(fixed_version_id: 2, priority_id: 7, category_id: 1, assigned_to_id: 2)
    end
    @request.session[:user_id] = 2
  end

  def with_hidden(role_id, *fields, &)
    hidden = { 'hiddenfields' => { role_id.to_s => fields.index_with('1') } }
    with_settings(plugin_redmine_issue_field_visibility: hidden, display_subprojects_issues: '1', &)
  end

  # the linked numbers in the report: open and total of the one value in use
  def counts(field)
    css_select("table.issue-report a[href*='#{field}=']").map(&:text).grep(/\A\d+\z/)
  end

  test "the report does not count the issues by a hidden field" do
    FIELDS.each_value do |field|
      with_hidden(1, field) do
        get :issue_report, params: { id: 1 }
        assert_response :success
        assert_select "table.issue-report a[href*='#{field}=']", 0
        FIELDS.values.without(field).each { |other| assert_equal %w(2 2), counts(other), "#{other} next to #{field}" }
      end
    end
  end

  test "the details and their CSV do not count the issues by a hidden field" do
    FIELDS.each do |detail, field|
      %w(html csv).each do |format|
        with_hidden(1) do
          get :issue_report_details, params: { id: 1, detail: detail, format: format }
          assert_response :success
          assert_match(format == 'csv' ? /,2$/ : /#{field}=/, response.body, detail)
        end

        with_hidden(1, field) do
          get :issue_report_details, params: { id: 1, detail: detail, format: format }
          assert_response :success
          if format == 'csv'
            assert_equal 1, response.body.lines.size, detail
          else
            assert_select '.issue-report-detailed', 0
            assert_select 'p', text: 'No data to display'
          end
        end
      end
    end
  end

  test "the report leaves out the issues of a subproject where the field is hidden" do
    FIELDS.each do |detail, field|
      association = field.delete_suffix('_id').to_sym
      count = lambda do
        User.current = User.find(2)
        Issue.count_and_group_by(project: Project.find(1), association: association, with_subprojects: true).sum { |row| row['total'].to_i }
      end
      with_hidden(1) { assert_equal 2, count.call, detail }
      with_hidden(2, field) { assert_equal 1, count.call, detail }
    end
  end

  test "the report counts by the other fields and for an administrator" do
    with_hidden(1, *FIELDS.values) do
      get :issue_report, params: { id: 1 }
      assert_select "a[href*='tracker_id=1']", text: '2'
      assert_select "a[href*='author_id=2']", text: '2'

      @request.session[:user_id] = 1
      get :issue_report, params: { id: 1 }
      FIELDS.each_value { |field| assert_equal %w(2 2), counts(field), field }
    end
  end
end
