# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# User 2 has role 1 in project 1, where the fields are hidden, and role 2 in
# project 2, where they are not. Sorting by a hidden field may not put an issue
# at the place its value has among the others.
class HiddenSortTest < ActiveSupport::TestCase
  fixtures :projects, :users, :email_addresses, :roles, :members, :member_roles,
           :issues, :issue_statuses, :versions, :trackers, :projects_trackers,
           :issue_categories, :enabled_modules, :enumerations, :time_entries

  # the lowest, middle and highest value per sorted column
  def values
    versions = %w(2031-01-01 2031-02-01 2031-03-01).map do |date|
      Version.create!(project_id: 2, name: "Version #{date}", effective_date: date, sharing: 'system')
    end
    categories = %w(a b c).map { |name| IssueCategory.create!(project_id: 2, name: name) }
    users = %w(Aa Bb Cc).map { |name| User.generate!(firstname: name, lastname: name) }
    {
      'assigned_to' => [:assigned_to_id, users.map(&:id)],
      'category' => [:category_id, categories.map(&:id)],
      'fixed_version' => [:fixed_version_id, versions.map(&:id)],
      'priority' => [:priority_id, [4, 5, 7]],
      'start_date' => [:start_date, %w(2031-01-01 2031-02-01 2031-03-01)],
      'due_date' => [:due_date, %w(2031-01-01 2031-02-01 2031-03-01)],
      'estimated_hours' => [:estimated_hours, [1, 2, 3]],
      'estimated_remaining_hours' => [:estimated_hours, [1, 2, 3]],
      'total_estimated_hours' => [:estimated_hours, [1, 2, 3]]
    }
  end

  setup do
    Setting.clear_cache
    User.current = User.find(2)
    @hidden = Issue.generate!(project_id: 1)
    @low, @high = Array.new(2) { Issue.generate!(project_id: 2) }
  end

  def with_hidden_fields(&)
    fields = RedmineIssueFieldVisibility::HIDEABLE_CORE_FIELDS.index_with { '1' }
    with_settings(plugin_redmine_issue_field_visibility: { 'hiddenfields' => { '1' => fields } }, &)
  end

  def sorted(column, order, issues = [@low, @hidden, @high])
    query = IssueQuery.new(name: '_', sort_criteria: [[column, order]],
                           filters: { 'issue_id' => { operator: '=', values: [issues.map(&:id).join(',')] } })
    query.issue_ids
  end

  test "an issue is not sorted by the hidden value" do
    values.each do |column, (attribute, (low, middle, high))|
      { @low => low, @hidden => middle, @high => high }.each { |issue, value| issue.update_columns(attribute => value) }
      assert_equal [@low, @hidden, @high].map(&:id), sorted(column, 'asc'), column
      assert_equal [@high, @hidden, @low].map(&:id), sorted(column, 'desc'), column

      with_hidden_fields do
        orders = [low, middle, high].map do |value|
          @hidden.update_columns(attribute => value)
          %w(asc desc).map { |order| sorted(column, order) }
        end
        assert_equal 1, orders.uniq.size, "#{column} follows the hidden value"
        assert_equal [@low.id, @high.id], orders[0][0] - [@hidden.id], column
        assert_equal [@high.id, @low.id], orders[0][1] - [@hidden.id], column
      end
    end
  end

  test "sorting by the total estimated time leaves out the hidden time of a subtask" do
    @low.update_columns(estimated_hours: 1)
    @high.update_columns(estimated_hours: 3)
    with_settings(cross_project_subtasks: 'system') { @hidden.reload.update!(parent_issue_id: @low.id) }
    @hidden.update_columns(estimated_hours: 9)
    pair = [@low.reload, @high]
    assert_equal [@high.id, @low.id], sorted('total_estimated_hours', 'asc', pair)
    with_hidden_fields { assert_equal [@low.id, @high.id], sorted('total_estimated_hours', 'asc', pair) }
  end

  test "sorting is unchanged for a user who sees the fields" do
    issues = [@low, @hidden, @high]
    issues.each_with_index { |issue, i| issue.update_columns(due_date: "2031-01-0#{i + 1}") }
    with_hidden_fields do
      User.current = User.find(1)
      assert_equal issues.map(&:id), sorted('due_date', 'asc')
    end
  end

  test "spent time is not sorted by the hidden value of its issue" do
    EnabledModule.create!(project_id: 2, name: 'time_tracking')
    TimeEntry.delete_all
    [@low, @hidden, @high].each { |issue| TimeEntry.generate!(issue: issue, hours: 1) }
    list = lambda do |column, order|
      TimeEntryQuery.new(name: '_', sort_criteria: [[column, order]]).results_scope.pluck(:issue_id)
    end
    values.slice('category', 'fixed_version').each do |name, (attribute, (low, middle, high))|
      column = "issue.#{name}"
      { @low => low, @hidden => middle, @high => high }.each { |issue, value| issue.update_columns(attribute => value) }
      assert_equal [@low, @hidden, @high].map(&:id), list.call(column, 'asc'), column
      with_hidden_fields do
        orders = [low, middle, high].map do |value|
          @hidden.update_columns(attribute => value)
          %w(asc desc).map { |order| list.call(column, order) }
        end
        assert_equal 1, orders.uniq.size, "#{column} follows the hidden value"
        assert_equal [@low.id, @high.id], orders[0][0] - [@hidden.id], column
      end
    end
  end
end
