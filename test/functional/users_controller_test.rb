# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

class RedmineIssueFieldVisibilityUsersControllerTest < Redmine::ControllerTest
  fixtures :projects, :users, :email_addresses, :user_preferences, :roles, :members, :member_roles,
           :issues, :issue_statuses, :trackers, :projects_trackers, :enabled_modules, :enumerations

  tests UsersController

  def setup
    Setting.clear_cache
    Issue.update_all(assigned_to_id: nil)
    # user 2 has role 1 in project 1 and role 2 in project 2
    Issue.where(id: [1, 4]).update_all(assigned_to_id: 3, status_id: 1)
    # redmine_people, when installed, asks a permission of its own for this page
    PeopleAcl.create(2, ['view_people']) if defined?(PeopleAcl)
    @request.session[:user_id] = 2
  end

  # open, closed and total
  def assigned_counts
    get :show, params: { id: 3 }
    assert_response :success
    css_select('table.issue-report tr').detect { |tr| tr.at_css('a[href*=assigned_to_id]') }.css('td:not(.name)').map { |td| td.text.strip }
  end

  def test_show_should_not_count_the_issues_whose_assignee_is_hidden
    assert_equal %w(2 0 2), assigned_counts
    with_settings(plugin_redmine_issue_field_visibility: { 'hiddenfields' => { '2' => { 'assigned_to_id' => '1' } } }) do
      assert_equal %w(1 0 1), assigned_counts
      Issue.where(id: 1).update_all(status_id: 5)
      assert_equal %w(0 1 1), assigned_counts
    end
  end
end
