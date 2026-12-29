require File.expand_path('../../test_helper', __FILE__)

class HiddenCoreFieldsTest < ActiveSupport::TestCase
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
           :workflows,
           :journals,
           :journal_details

  setup do
    Setting.clear_cache
    @issue = Issue.find 1
    @issue.update_columns estimated_hours: 12, assigned_to_id: 3

    User.current = @user = User.find 2
  end

  test "should have no hidden core fields by default" do
    assert_equal [], @issue.hidden_core_fields
    assert_equal [], RedmineIssueFieldVisibility::hidden_core_fields(@user, @issue.project)
    assert @issue.safe_attribute_names.include?('estimated_hours')
  end

  test "should hide field for role" do
    with_settings('plugin_redmine_issue_field_visibility' => {
      'hiddenfields' => {
        '1' => {
          'estimated_hours' => '1'
        }
      }
    }) do
      issue = Issue.find 1
      assert_equal %w(estimated_hours), RedmineIssueFieldVisibility::hidden_core_fields(@user, issue.project)
      assert_equal %w(estimated_hours), issue.hidden_core_fields
      assert !@issue.safe_attribute_names.include?('estimated_hours')
    end
  end

  test "should hide fields for the project the issue is moved into" do
    with_settings('plugin_redmine_issue_field_visibility' => {
      'hiddenfields' => {
        '1' => {
          'estimated_hours' => '1'
        }
      }
    }) do
      issue = Issue.new
      # without a project: the roles of every membership, Developer hides nothing
      assert_equal [], issue.hidden_core_fields
      issue.project = Project.find 1
      assert_equal %w(estimated_hours), issue.hidden_core_fields
      assert !issue.safe_attribute_names.include?('estimated_hours')
    end
  end

  test "should load the project once for the issues of one project" do
    hide_for('1') do
      ids = Issue.where(project_id: 1).limit(5).pluck(:id)
      assert_equal 5, ids.size
      issues = ids.map { |id| Issue.find(id) }
      count = queries(/FROM .projects. WHERE/) do
        issues.each { |issue| assert_equal %w(estimated_hours), issue.hidden_core_fields }
      end
      assert_equal 1, count
    end
  end

  test "should load the roles of all memberships at once without a project" do
    user = User.generate!
    count_for = lambda do |projects|
      projects.each { |project| Member.create!(principal: user, project: project, roles: [Role.find(1)]) }
      queries(/.roles./) { assert_equal %w(estimated_hours), RedmineIssueFieldVisibility.hidden_core_fields(User.find(user.id)) }
    end
    hide_for('1') do
      few = count_for.call(Project.active.first(1))
      many = count_for.call(Project.active.offset(1).first(4))
      assert_equal few, many
    end
  end

  test "should not look up the roles of the user per project" do
    user = User.generate!
    projects = Project.active.first(5)
    projects.each { |project| Member.create!(principal: user, project: project, roles: [Role.find(1)]) }
    hide_for('1') do
      counts = [3, 5].map do |size|
        User.current = User.find(user.id)
        queries(/FROM .(members|roles)./) do
          projects.first(size).each { |project| assert_equal %w(estimated_hours), Issue.new(project: project).hidden_core_fields }
        end
      end
      assert_equal counts.first, counts.last
    end
  end

  test "should not give one user the answer of another user" do
    other = User.find(3) # Developer in project 1, user 2 is Manager
    hide_for('1') do
      # from the second project on the memberships are kept, so ask another one first
      [@user, other].each { |user| RedmineIssueFieldVisibility.hidden_core_fields(user, Project.find(2)) }
      assert_equal %w(estimated_hours), Issue.find(1).hidden_core_fields
      User.current = other
      assert_equal [], Issue.find(1).hidden_core_fields
      User.current = User.anonymous
      assert_equal [], Issue.find(1).hidden_core_fields
      User.current = @user
      assert_equal %w(estimated_hours), Issue.find(1).hidden_core_fields
      issue = Issue.find(1)
      issue.with_hidden_core_fields_for_user(other) { assert_equal [], issue.hidden_core_fields }
    end
  end

  test "should keep the projects of a user apart" do
    # user 2 is Manager in project 1 and Developer in project 2
    hide_for('1') do
      in_project2 = Issue.where(project_id: 2).pick(:id)
      issues = [1, 1, in_project2, in_project2].map { |id| Issue.find(id) }
      count = queries(/FROM .projects. WHERE/) do
        assert_equal [%w(estimated_hours), %w(estimated_hours), [], []], issues.map(&:hidden_core_fields)
      end
      assert_equal 2, count
    end
  end

  test "should follow a change of the settings or the roles" do
    hide_for('2') { assert_equal [], Issue.find(1).hidden_core_fields }
    hide_for('1') { assert_equal %w(estimated_hours), Issue.find(1).hidden_core_fields }
    hide_for('2') do
      assert_equal [], Issue.find(1).hidden_core_fields
      Member.find_by(user_id: 2, project_id: 1).update!(role_ids: [2])
      User.current = User.find(2)
      assert_equal %w(estimated_hours), Issue.find(1).hidden_core_fields
      Member.find_by(user_id: 2, project_id: 1).update!(role_ids: [1])
      User.current.reload
      assert_equal [], Issue.find(1).hidden_core_fields
    end
  end

  test "should not remember anything from one request to the next" do
    hide_for('1') do
      Issue.find(1).hidden_core_fields
      assert RedmineIssueFieldVisibility::HiddenFieldsMemo.fields.present?
      Rails.application.executor.wrap { nil }
      assert_nil RedmineIssueFieldVisibility::HiddenFieldsMemo.fields
    end
  end

  private

  # The symbol is the key the plugin reads: Setting caches a string key apart.
  def hide_for(role_id, &)
    hidden = { 'hiddenfields' => { role_id => { 'estimated_hours' => '1' } } }
    with_settings({ plugin_redmine_issue_field_visibility: hidden }, &)
  end

  def queries(pattern, &)
    count = 0
    counter = ->(*, payload) { count += 1 if !payload[:cached] && payload[:sql].match?(pattern) }
    ActiveSupport::Notifications.subscribed(counter, 'sql.active_record', &)
    count
  end
end
