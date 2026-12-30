require File.expand_path('../../test_helper', __FILE__)

class RedmineIssueFieldVisibilityVersionsControllerTest < Redmine::ControllerTest
  fixtures :projects,
           :users,
           :roles,
           :members,
           :member_roles,
           :issues,
           :issue_statuses,
           :versions,
           :trackers,
           :projects_trackers,
           :issue_categories,
           :enabled_modules,
           :enumerations,
           :workflows

  tests VersionsController

  # a Symbol key, like Setting.plugin_redmine_issue_field_visibility reads it
  # (Setting caches per key as given)
  HIDE_ESTIMATED_HOURS = {
    plugin_redmine_issue_field_visibility: {
      'hiddenfields' => { '1' => { 'estimated_hours' => '1' } }
    }
  }

  def setup
    Setting.clear_cache
    @version = Version.create!(project_id: 1, name: 'IFV')
    Issue.find(1).update_columns fixed_version_id: @version.id, estimated_hours: 12, done_ratio: 0

    User.current = User.find 2
    @request.session[:user_id] = 2
  end

  def test_show_should_display_estimated_time_when_not_hidden
    get :show, params: { id: @version.id }
    assert_response :success
    assert_select '.time-tracking td.total-hours', text: /12[:.]00/
  end

  def test_show_should_not_display_estimated_time_when_hidden
    with_settings(HIDE_ESTIMATED_HOURS) do
      get :show, params: { id: @version.id }
      assert_response :success
      assert_select '.time-tracking td.total-hours', text: /12[:.]00/, count: 0
    end
  end

  def test_version_totals_should_be_zero_when_estimated_time_is_hidden
    version = Version.find @version.id
    assert_equal 12.0, version.visible_fixed_issues.estimated_hours
    assert_equal 12.0, version.estimated_hours
    if version.respond_to?(:estimated_remaining_hours)
      assert_equal 12.0, version.visible_fixed_issues.estimated_remaining_hours
      assert_equal 12.0, version.estimated_remaining_hours
    end

    with_settings(HIDE_ESTIMATED_HOURS) do
      version = Version.find @version.id
      assert_equal 0, version.visible_fixed_issues.estimated_hours
      assert_equal 0, version.estimated_hours
      if version.respond_to?(:estimated_remaining_hours)
        assert_equal 0, version.visible_fixed_issues.estimated_remaining_hours
        assert_equal 0, version.estimated_remaining_hours
      end
    end
  end

  def test_version_totals_should_follow_the_current_user
    with_settings(HIDE_ESTIMATED_HOURS) do
      version = Version.find @version.id
      assert_equal 0, version.visible_fixed_issues.estimated_hours
      User.current = User.find 1
      assert_equal 12.0, version.visible_fixed_issues.estimated_hours
    end
  end

  # A shared version has issues of projects where the user has other roles:
  # user 2 has role 1 in project 1 and role 2 in project 2.
  def hide_in_second_project(*fields, &)
    @version.update!(sharing: 'system', status: 'open')
    @shown = Issue.find(1)
    @hidden = Issue.find(4)
    @hidden.update_columns(fixed_version_id: @version.id, estimated_hours: 30, done_ratio: 50, assigned_to_id: 3,
                           priority_id: IssuePriority.find_by!(name: 'Urgent').id)
    @shown.update_columns(done_ratio: 0, assigned_to_id: 2, category_id: 1, priority_id: IssuePriority.find_by!(name: 'Low').id)
    hidden = fields.index_with { '1' }
    with_settings(plugin_redmine_issue_field_visibility: { 'hiddenfields' => { '2' => hidden } }, &)
  end

  def listed_issues
    css_select('table.related-issues tr.issue input[name="ids[]"]').map { |input| input['value'].to_i }.sort
  end

  def test_estimated_time_should_leave_out_the_issues_it_is_hidden_for
    hide_in_second_project do
      get :show, params: { id: @version.id }
      assert_select '.time-tracking td.total-hours', text: /42[:.]00/
    end
    hide_in_second_project('estimated_hours') do
      get :show, params: { id: @version.id }
      assert_select '.time-tracking td.total-hours', text: /12[:.]00/, count: 2
      assert_select '.time-tracking td.total-hours', text: /42[:.]00|27[:.]00/, count: 0

      version = Version.find(@version.id)
      assert_equal 12.0, version.estimated_hours
      assert_equal 12.0, version.estimated_remaining_hours
      User.current = User.find(1)
      assert_equal 42.0, version.estimated_hours
      assert_equal 27.0, version.estimated_remaining_hours
    end
    hide_in_second_project('fixed_version_id') do
      User.current = User.find(2)
      version = Version.find(@version.id)
      assert_equal 12.0, version.estimated_hours
      assert_equal 12.0, version.estimated_remaining_hours
    end
  end

  def test_progress_should_not_be_weighted_by_a_hidden_estimated_time
    hide_in_second_project do
      # (12 * 0 + 30 * 50) / 42
      assert_in_delta 35.7, Version.find(@version.id).visible_fixed_issues.completed_percent, 0.1
    end
    hide_in_second_project('estimated_hours') do
      # both issues count the same
      assert_in_delta 25.0, Version.find(@version.id).visible_fixed_issues.completed_percent, 0.1
      @hidden.update_columns(status_id: 5)
      assert_in_delta 50.0, Version.find(@version.id).visible_fixed_issues.closed_percent, 0.1
    end
  end

  def test_show_should_leave_out_issues_whose_version_is_hidden
    TimeEntry.where(issue_id: [1, 4]).delete_all
    { 1 => 3, 4 => 5 }.each do |id, hours|
      TimeEntry.generate!(issue: Issue.find(id), project: Issue.find(id).project, hours: hours, user: User.find(2), author: User.find(2))
    end
    hide_in_second_project do
      get :show, params: { id: @version.id }
      assert_equal [1, 4], listed_issues
      assert_select '.progress-info', text: /2 issues/
      assert_equal 8.0, Version.find(@version.id).spent_hours
    end
    hide_in_second_project('fixed_version_id') do
      get :show, params: { id: @version.id }
      assert_equal [1], listed_issues
      assert_select '.progress-info', text: /1 issue\b/
      assert_equal 3.0, Version.find(@version.id).spent_hours
      assert_select '#status_by_form'

      get :show, params: { id: @version.id, format: 'txt' }
      assert_includes response.body, '#1:'
      assert_not_includes response.body, '#4:'
    end
  end

  def test_show_should_be_empty_when_every_issue_has_its_version_hidden
    hide_in_second_project('fixed_version_id') do
      Issue.find(1).update_columns(fixed_version_id: nil)
      get :show, params: { id: @version.id }
      assert_response :success
      assert_equal [], listed_issues
      assert_select '.progress-info', text: /No issues for this version/
      assert_select '#status_by_form', 0
    end
  end

  def test_visible_fixed_issues_should_follow_the_user_and_a_reload
    hide_in_second_project('fixed_version_id') do
      version = Version.find(@version.id)
      assert_equal [1], version.visible_fixed_issues.map(&:id)
      User.current = User.find(1)
      assert_equal [1, 4], version.visible_fixed_issues.map(&:id).sort
      User.current = User.find(2)
      assert_equal 1, version.visible_fixed_issues.open_count
      Issue.find(1).update_columns(fixed_version_id: nil)
      assert_equal 0, version.reload.visible_fixed_issues.open_count
    end
  end

  def test_roadmap_should_leave_out_issues_whose_version_is_hidden
    hide_in_second_project do
      get :index, params: { project_id: 2 }
      assert_select "article #version-#{@version.id}"
      assert_equal [4], listed_issues
    end
    # as for a shared version without issues of the project
    hide_in_second_project('fixed_version_id') do
      get :index, params: { project_id: 2 }
      assert_response :success
      assert_select "article #version-#{@version.id}", 0
      assert_equal [], listed_issues

      get :index, params: { project_id: 1 }
      assert_select "article #version-#{@version.id}"
      assert_equal [1], listed_issues & [1, 4]
    end
  end

  def test_the_list_of_issues_should_leave_out_a_hidden_assignee_and_priority
    hide_in_second_project do
      get :show, params: { id: @version.id }
      assert_select "tr.issue.priority-#{@hidden.priority_id}", 1
    end
    hide_in_second_project('assigned_to_id', 'priority_id') do
      with_settings(gravatar_enabled: '1') do
        [[:show, { id: @version.id }], [:index, { project_id: 2 }]].each do |action, params|
          get action, params: params
          row = css_select('table.related-issues tr.issue').detect { |tr| tr.text.include?(@hidden.subject) }
          assert_equal '', row.css('td.assigned_to').text.strip
          assert_empty row.css('td.assigned_to *')
          assert_no_match(/priority-/, row['class'])
          assert_no_match(/priority-/, row.at_css('td.subject a')['class'])
        end
      end
    end
  end

  def test_issues_by_should_not_count_the_issues_the_field_is_hidden_for
    { 'assigned_to' => ['John Smith', 'Dave Lopper'], 'priority' => ['Low', 'Urgent'] }.each do |criteria, (shown, hidden)|
      hide_in_second_project do
        get :status_by, params: { id: @version.id, status_by: criteria }, xhr: true
        assert_include shown, response.body
        assert_include hidden, response.body
      end
      hide_in_second_project("#{criteria}_id") do
        get :status_by, params: { id: @version.id, status_by: criteria }, xhr: true
        assert_response :success
        assert_include shown, response.body
        assert_not_include hidden, response.body

        get :show, params: { id: @version.id, status_by: criteria }
        assert_equal [shown], css_select('#status_by td > a').map(&:text)
      end
    end
  end

  def test_issues_by_should_have_no_data_when_the_field_is_hidden_everywhere
    with_settings(plugin_redmine_issue_field_visibility: { 'hiddenfields' => { '1' => { 'category_id' => '1' } } }) do
      Issue.find(1).update_columns(category_id: 1)
      get :show, params: { id: @version.id, status_by: 'category' }
      assert_response :success
      assert_select '#status_by table', 0
      assert_select '#status_by p em'
    end
  end
end
