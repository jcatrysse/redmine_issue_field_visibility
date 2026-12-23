# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

class HiddenIssuesTest < ActiveSupport::TestCase
  fixtures :projects, :users, :roles, :members, :member_roles, :trackers, :issues,
           :projects_trackers, :enabled_modules, :issue_statuses, :enumerations

  setup { Setting.clear_cache }

  def with_hidden_estimated_hours(role_ids, &)
    hidden = { 'hiddenfields' => role_ids.to_h { |id| [id.to_s, { 'estimated_hours' => '1' }] } }
    with_settings(plugin_redmine_issue_field_visibility: hidden, &)
  end

  # the roles decide in one go what hidden_core_fields decides per project
  test "without_hidden_issues agrees with hidden_core_fields in every project" do
    Member.create!(project_id: 3, principal: Group.non_member, role_ids: [2])
    Member.create!(project_id: 4, principal: Group.anonymous, role_ids: [1])
    Project.all.each { |project| Issue.generate!(project: project) }
    role_ids = [1, 2, Role.non_member.id, Role.anonymous.id]
    user_ids = [1, 2, 3, 8, 9, 6]
    checked = 0
    (0..role_ids.size).flat_map { |n| role_ids.combination(n).to_a }.each do |hiding|
      with_hidden_estimated_hours(hiding) do
        user_ids.each do |user_id|
          user = User.find(user_id)
          expected = Issue.visible(user).to_a.reject do |issue|
            RedmineIssueFieldVisibility.hidden_core_fields(user, issue.project).include?('estimated_hours')
          end
          scope = RedmineIssueFieldVisibility.without_hidden_issues(Issue.visible(user), 'estimated_hours', user)
          assert_equal expected.map(&:id).sort, scope.pluck(:id).sort, "#{user} with roles #{hiding} hiding"
          checked += 1
        end
      end
    end
    assert_equal 96, checked
  end

  test "a total without hidden subtasks is summed once per user" do
    parent = Issue.generate!(project_id: 2, estimated_hours: 2)
    with_settings(cross_project_subtasks: 'system') do
      Issue.generate!(project_id: 1, parent_issue_id: parent.id, estimated_hours: 1)
    end
    parent.reload
    sums = 0
    counter = ->(*, payload) { sums += 1 if payload[:sql].start_with?('SELECT SUM') }
    with_hidden_estimated_hours([1]) do
      ActiveSupport::Notifications.subscribed(counter, 'sql.active_record') do
        RedmineIssueFieldVisibility.hide_values do
          User.current = User.find(2)
          assert_equal [2.0] * 3, Array.new(3) { parent.total_estimated_hours }
          User.current = User.find(1)
          assert_equal 3.0, parent.total_estimated_hours
        end
      end
    end
    assert_equal 2, sums
  end

  test "without_hidden_issues returns the scope itself when nothing is hidden" do
    scope = Issue.all
    with_hidden_estimated_hours([]) do
      assert_same scope, RedmineIssueFieldVisibility.without_hidden_issues(scope, 'estimated_hours', User.find(2))
    end
  end
end
