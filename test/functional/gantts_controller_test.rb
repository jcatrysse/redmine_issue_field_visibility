require File.expand_path('../../test_helper', __FILE__)

class RedmineIssueFieldVisibilityGanttsControllerTest < Redmine::ControllerTest
  fixtures :projects,
           :users,
           :roles,
           :members,
           :member_roles,
           :issues,
           :issue_statuses,
           :trackers,
           :projects_trackers,
           :enabled_modules,
           :enumerations,
           :versions

  tests GanttsController

  def setup
    Setting.clear_cache
    Issue.find(1).update_columns start_date: Date.today, due_date: Date.today, assigned_to_id: 3
    @request.session[:user_id] = 2
  end

  def tooltip
    css_select('div.tooltip span.tip').detect { |tip| tip.text.include?('#1:') } # not #10, #11 ...
  end

  def test_tooltip_should_show_the_fields
    get :show, params: { project_id: 1 }
    assert_response :success
    assert_match /Assignee: .*Dave Lopper/, tooltip.text
    assert_match /Priority:/, tooltip.text
  end

  def test_tooltip_should_leave_out_hidden_fields
    with_settings('plugin_redmine_issue_field_visibility' => {
      'hiddenfields' => { '1' => { 'assigned_to_id' => '1', 'priority_id' => '1' } }
    }) do
      get :show, params: { project_id: 1 }
      assert_response :success
      text = tooltip.text
      assert_match /Status:/, text
      assert_match /Start date:/, text
      assert_no_match /Assignee|Dave Lopper/, text
      assert_no_match /Priority/, text
    end
  end

  def test_subject_should_leave_out_a_hidden_assignee_and_priority
    with_settings(gravatar_enabled: '1') do
      get :show, params: { project_id: 1 }
      assert_select '#issue-1 img.gravatar'
      assert_select '#issue-1 a.issue.priority-lowest'
      hidden = { 'hiddenfields' => { '1' => { 'assigned_to_id' => '1', 'priority_id' => '1' } } }
      with_settings('plugin_redmine_issue_field_visibility' => hidden) do
        get :show, params: { project_id: 1 }
        assert_select '#issue-1 a.issue'
        assert_select '#issue-1 img.gravatar', 0
        assert_select '#issue-1 a[class*=priority]', 0
      end
    end
  end

  # like an issue without a target version, listed before the versions
  def test_issue_should_not_be_listed_below_a_hidden_version
    Issue.find(1).update_columns(fixed_version_id: 3)
    Issue.where(project_id: 1).where.not(id: 1).update_all(fixed_version_id: nil)
    get :show, params: { project_id: 1 }
    assert_select '#version-3'
    hidden = { 'hiddenfields' => { '1' => { 'fixed_version_id' => '1' } } }
    with_settings('plugin_redmine_issue_field_visibility' => hidden) do
      get :show, params: { project_id: 1 }
      assert_select '#issue-1'
      assert_select '#version-3', 0
      assert_equal 3, Issue.find(1).fixed_version_id
    end
  end
end
