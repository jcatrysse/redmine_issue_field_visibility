# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# User 2 has role 1 in projects 1 and 5, where the fields are hidden, and role 2
# in project 2, where they are not. A filter on a hidden field answers for a
# whole project, never for the value of one issue.
class HiddenFiltersTest < ActiveSupport::TestCase
  fixtures :projects, :users, :email_addresses, :roles, :members, :member_roles,
           :issues, :issue_statuses, :versions, :trackers, :projects_trackers,
           :issue_categories, :enabled_modules, :enumerations, :custom_fields,
           :custom_values, :custom_fields_projects, :custom_fields_trackers,
           :time_entries, :journals, :journal_details, :groups_users

  FIELDS = RedmineIssueFieldVisibility::HIDEABLE_CORE_FIELDS

  setup do
    Setting.clear_cache
    User.current = User.find(2)
    Issue.where(project_id: 5).update_all(project_id: 1)
    version_values = { status: 'open', effective_date: User.current.today }
    category = IssueCategory.create!(project_id: 2, name: 'Second')
    version = Version.create!(project_id: 2, name: 'Second', **version_values)
    Version.find(3).update_columns(version_values)
    values = { assigned_to_id: 3, start_date: User.current.today, due_date: User.current.today,
               estimated_hours: 4, description: 'Zeppelin', priority_id: 7 }
    @with_values = [Issue.generate!(project_id: 1), Issue.generate!(project_id: 2)]
    @with_values[0].update_columns(values.merge(category_id: 1, fixed_version_id: 3))
    @with_values[1].update_columns(values.merge(category_id: category.id, fixed_version_id: version.id))
    @without_values = [Issue.generate!(project_id: 1), Issue.generate!(project_id: 2)]
    @without_values.each do |issue|
      issue.update_columns(assigned_to_id: nil, start_date: nil, due_date: nil, estimated_hours: nil,
                           description: '', priority_id: 4, category_id: nil, fixed_version_id: nil)
    end
    @issues = @with_values + @without_values
    @group = Group.generate!
    @group.users << User.find(3)
    @categories = ['1', category.id.to_s]
    @versions = ['3', version.id.to_s]
  end

  def with_hidden_fields(fields = FIELDS, roles = %w(1), &)
    hidden = { 'hiddenfields' => roles.index_with { fields.index_with { '1' } } }
    with_settings(plugin_redmine_issue_field_visibility: hidden, &)
  end

  def filter_values
    today = User.current.today.to_s
    {
      'assigned_to_id' => ['3'], 'member_of_group' => [@group.id.to_s], 'assigned_to_role' => ['2'],
      'fixed_version_id' => @versions, 'fixed_version.due_date' => [today, today], 'fixed_version.status' => ['open'],
      'category_id' => @categories, 'description' => ['zeppelin'], 'priority_id' => ['7'],
      'start_date' => [today, today], 'due_date' => [today, today], 'estimated_hours' => %w(4 5)
    }
  end

  def matching(query_class, name, operator, values)
    query = query_class.new(name: '_', filters: { name => { operator: operator, values: values } })
    assert query.valid?, "#{name} #{operator}: #{query.errors.full_messages}"
    records = query.base_scope
    ids = query_class == TimeEntryQuery ? records.pluck(:issue_id) : records.pluck(:id)
    @issues.select { |issue| ids.include?(issue.id) }
  end

  def operators(query_class, type)
    # the values of a relative date are numbers of days; other plugins add
    # operators to the list types, which core's filters ignore
    operators = query_class.operators_by_filter_type[type].grep_v(/t[+-]/)
    type.to_s.start_with?('list') ? operators - %w(>= <=) : operators
  end

  test "every hideable field has its filters covered" do
    assert_empty FIELDS - filter_values.keys
    assert_equal RedmineIssueFieldVisibility::Patches::IssueQueryPatch::FILTERS.keys.sort, filter_values.keys.sort
  end

  test "a filter does not tell the hidden value of an issue" do
    told = []
    checked = 0
    types = IssueQuery.new(project: Project.find(1)).available_filters.transform_values { |filter| filter[:type] }
    filter_values.each do |name, values|
      operators(IssueQuery, types.fetch(name)).each do |operator|
        unlimited = matching(IssueQuery, name, operator, values)
        with_hidden_fields do
          limited = matching(IssueQuery, name, operator, values)
          in_hidden, in_visible = limited.partition { |issue| issue.project_id == 1 }
          assert_equal unlimited.select { |issue| issue.project_id == 2 }, in_visible, "#{name} #{operator}"
          assert_equal operator == '!' ? 2 : 0, in_hidden.size, "#{name} #{operator}"
        end
        told << name if unlimited.count { |issue| issue.project_id == 1 } == 1
        checked += 1
      end
    end
    # without the plugin settings every one of these filters separates the two issues
    assert_equal filter_values.keys, told.uniq
    assert_operator checked, :>, 80
  end

  test "a filter on a custom field of the assignee does not tell the hidden assignee" do
    field = UserCustomField.create!(name: 'Office', field_format: 'string', is_filter: true, visible: true)
    CustomValue.create!(customized: User.find(3), custom_field: field, value: 'Ostend')
    name = "assigned_to.cf_#{field.id}"
    assert_equal @with_values, matching(IssueQuery, name, '=', ['Ostend'])
    with_hidden_fields do
      assert_equal [@with_values[1]], matching(IssueQuery, name, '=', ['Ostend'])
      assert_equal @issues - [@with_values[1]], matching(IssueQuery, name, '!', ['Ostend'])
      assert_not_includes IssueQuery.new(project: Project.find(1)).available_filters.keys, name
      assert_includes IssueQuery.new(project: Project.find(2)).available_filters.keys, name
    end
  end

  test "a filter on a field that is not hidden is unchanged" do
    with_hidden_fields(%w(category_id)) do
      assert_equal @with_values, matching(IssueQuery, 'assigned_to_id', '=', ['3'])
    end
    with_hidden_fields do
      User.current = User.find(1)
      assert_equal @with_values, matching(IssueQuery, 'assigned_to_id', '=', ['3'])
    end
  end

  test "a saved filter on a field hidden in the project does not tell the value" do
    with_hidden_fields do
      query = IssueQuery.new(name: '_', project: Project.find(1), filters: { 'assigned_to_id' => { operator: '=', values: ['3'] } })
      assert_not_includes query.available_filters.keys, 'assigned_to_id'
      assert_empty @issues.map(&:id) & query.issue_ids
    end
  end

  test "the filters on a hidden field are not offered in its project" do
    names = filter_values.keys
    with_hidden_fields do
      assert_empty IssueQuery.new(project: Project.find(1)).available_filters.keys & names
      assert_empty names - IssueQuery.new(project: Project.find(2)).available_filters.keys
    end
  end

  test "a filter of the spent time list does not tell the hidden value of an issue" do
    @issues.each { |issue| TimeEntry.generate!(issue: issue, hours: 1) }
    EnabledModule.create!(project_id: 2, name: 'time_tracking')
    { 'issue.category_id' => [@categories, %w(= ! !* *)], 'issue.fixed_version_id' => [@versions, %w(= !)] }.each do |name, (values, operators)|
      operators.each do |operator|
        unlimited = matching(TimeEntryQuery, name, operator, values)
        assert_equal 1, unlimited.count { |issue| issue.project_id == 1 }, "#{name} #{operator}"
        with_hidden_fields do
          in_hidden, in_visible = matching(TimeEntryQuery, name, operator, values).partition { |issue| issue.project_id == 1 }
          assert_equal unlimited.select { |issue| issue.project_id == 2 }, in_visible, "#{name} #{operator}"
          assert_equal operator == '!' ? 2 : 0, in_hidden.size, "#{name} #{operator}"
        end
      end
    end
  end

  test "grouping by a hidden field leaves out the issues it is hidden for" do
    { 'assigned_to' => User.find(3), 'priority' => IssuePriority.find(7), 'due_date' => User.current.today }.each do |group_by, group|
      query = lambda do
        IssueQuery.new(name: '_', group_by: group_by, filters: { 'issue_id' => { operator: '=', values: [@issues.map(&:id).join(',')] } })
      end
      assert_equal 2, query.call.result_count_by_group[group], group_by
      with_hidden_fields do
        assert_equal 1, query.call.result_count_by_group[group], group_by
        assert_equal 2, query.call.result_count_by_group.size, group_by
        assert_equal [@with_values[1], @without_values[1]].map(&:id).sort, query.call.issue_ids.sort, group_by
      end
    end
    with_hidden_fields do
      query = IssueQuery.new(name: '_', group_by: 'tracker', filters: { 'issue_id' => { operator: '=', values: [@issues.map(&:id).join(',')] } })
      assert_equal 4, query.issue_count
      # Redmine does not group time entries by the fields of their issue
      assert_not TimeEntryQuery.new(name: '_', group_by: 'issue.category').grouped?
    end
  end
end
