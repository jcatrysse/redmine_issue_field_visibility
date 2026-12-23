# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)
require 'csv'
require 'zlib'

# User 2 has role 1 in projects 1 and 5, where the fields are hidden, and role 2
# in project 2, where they are not. The issue list over all projects keeps the
# columns, so every row has to leave out its own hidden fields.
class RedmineIssueFieldVisibilityIssuesExportTest < Redmine::ControllerTest
  fixtures :projects, :users, :email_addresses, :roles, :members, :member_roles,
           :issues, :issue_statuses, :issue_relations, :versions, :trackers,
           :projects_trackers, :issue_categories, :enabled_modules, :enumerations,
           :workflows, :custom_fields, :custom_values, :custom_fields_projects,
           :custom_fields_trackers, :time_entries, :journals, :journal_details,
           :attachments, :watchers, :queries

  tests IssuesController

  HIDDEN = %w(assigned_to_id category_id due_date estimated_hours description priority_id)
  COLUMNS = %w(id subject assigned_to category due_date estimated_hours
               estimated_remaining_hours total_estimated_hours priority description)
  VALUES = ['Dave Lopper', 'Printing', '2031-05-17', '12.50', '12.50', '12.50', 'Urgent', 'Text of the hidden issue']

  setup do
    Setting.clear_cache
    Issue.update_all(estimated_hours: nil)
    Issue.find(1).update_columns(
      assigned_to_id: 3, category_id: 1, due_date: '2031-05-17', estimated_hours: 12.5, done_ratio: 0,
      priority_id: IssuePriority.find_by!(name: 'Urgent').id, description: 'Text of the hidden issue'
    )
    Issue.find(4).update_columns(
      due_date: '2031-06-18', estimated_hours: 3.25, done_ratio: 0, description: 'Text of the visible issue'
    )
    User.current = nil
    @request.session[:user_id] = 2
  end

  def with_hidden_fields(fields = HIDDEN, roles = %w(1), &)
    hidden = { 'hiddenfields' => roles.index_with { fields.index_with { '1' } } }
    with_settings(plugin_redmine_issue_field_visibility: hidden,
                  date_format: '%Y-%m-%d', timespan_format: 'decimal', default_language: 'en', &)
  end

  def list_params(extra = {})
    { format: 'html', set_filter: 1, f: ['issue_id'], op: { issue_id: '=' }, v: { issue_id: ['1,4'] }, c: COLUMNS }.merge(extra)
  end

  def csv_rows
    assert_response :success
    CSV.parse(response.body, headers: true).index_by { |row| row['#'] }
  end

  # the text is UTF-16BE inside compressed content streams
  def pdf_text
    assert_response :success
    response.body.b.scan(/stream\r?\n(.*?)endstream/m).map do |(data)|
      Zlib::Inflate.inflate(data)
    rescue Zlib::Error
      ''
    end.join.delete("\x00")
  end

  def test_csv_should_leave_out_the_fields_hidden_in_the_project_of_the_issue
    with_hidden_fields([]) do
      get :index, params: list_params(format: 'csv')
      assert_equal VALUES, csv_rows['1'].fields[2..]
    end

    with_hidden_fields do
      get :index, params: list_params(format: 'csv')
      rows = csv_rows
      assert_equal %w(1 4), rows.keys.sort
      assert_equal 'Cannot print recipes', rows['1']['Subject']
      assert_equal [nil] * 8, rows['1'].fields[2..].map(&:presence)
      assert_equal ['John Smith', nil, '2031-06-18', '3.25', '3.25', '3.25', 'Low', 'Text of the visible issue'],
                   rows['4'].fields[2..].map(&:presence)
    end
  end

  def test_csv_with_all_columns_should_leave_out_the_hidden_fields
    with_hidden_fields do
      get :index, params: list_params(format: 'csv', c: %w(all_inline description))
      row = csv_rows['1'].to_s
      ['Dave Lopper', 'Printing', '2031-05-17', '12.50', 'Urgent', 'Text of the hidden issue'].each do |value|
        assert_not_includes row, value
      end
      assert_includes row, 'Cannot print recipes'
    end
  end

  def test_csv_should_decide_once_per_project
    ids = Issue.where(project_id: [1, 2]).pluck(:id)
    assert_operator ids.size, :>, 5
    user = User.find(2)
    with_hidden_fields do
      [[nil, []], [1, HIDDEN], [2, []]].each do |project_id, fields|
        RedmineIssueFieldVisibility.expects(:hidden_core_fields).
          with { |u, project| u == user && project&.id == project_id }.once.returns(fields)
      end
      get :index, params: list_params(format: 'csv', v: { issue_id: [ids.join(',')] })
      assert_equal ids.size, csv_rows.size
    end
  end

  def test_exports_should_not_look_up_roles_per_row
    ids = Issue.where(project_id: [1, 2, 3]).pluck(:id)
    few = [1, 4, ids.find { |id| Issue.find(id).project_id == 3 }]
    many = ids
    assert_operator many.size, :>, few.size + 4
    Issue.where(id: many).update_all(assigned_to_id: 3, category_id: 1, description: 'Same text')
    with_hidden_fields(HIDDEN, [Role.non_member.id.to_s, '1']) do
      %w(csv pdf atom).each do |format|
        sizes = [few, few, many].map do |list|
          queries = []
          counter = ->(*, payload) { queries << payload[:sql] if /\b(members|member_roles|roles|settings|projects)\b/.match?(payload[:sql]) }
          ActiveSupport::Notifications.subscribed(counter, 'sql.active_record') do
            get :index, params: list_params(format: format, v: { issue_id: [list.join(',')] })
          end
          assert_response :success
          queries.size
        end
        # the first request warms the caches
        assert_equal sizes[1], sizes[2], "#{format}: #{few.size} rows and #{many.size} rows"
      end
    end
  end

  def test_pdf_should_leave_out_the_fields_hidden_in_the_project_of_the_issue
    params = list_params(format: 'pdf', t: %w(estimated_hours estimated_remaining_hours))
    with_settings(date_format: '%Y-%m-%d') { get :index, params: params }
    text = pdf_text
    ['Dave Lopper', '2031-05-17', '12.50', 'Estimated time: 15.75'].each { |value| assert_includes text, value }

    with_hidden_fields do
      get :index, params: params
      text = pdf_text
      ['Dave Lopper', 'Printing', '2031-05-17', '12.50', 'Urgent', 'Text of the hidden issue', '15.75'].each do |value|
        assert_not_includes text, value
      end
      ['Cannot print recipes', '2031-06-18', 'Text of the visible issue',
       'Estimated time: 3.25', 'Estimated remaining time: 3.25'].each { |value| assert_includes text, value }
    end
  end

  def test_atom_should_leave_out_the_description_hidden_in_the_project_of_the_issue
    with_hidden_fields do
      get :index, params: list_params(format: 'atom')
      assert_response :success
      assert_includes response.body, 'Cannot print recipes'
      assert_includes response.body, 'Text of the visible issue'
      assert_not_includes response.body, 'Text of the hidden issue'
    end
  end

  def test_totals_should_not_count_hidden_estimated_time
    params = list_params(t: %w(estimated_hours estimated_remaining_hours), group_by: 'project')
    with_hidden_fields([]) do
      get :index, params: params
      assert_select '.query-totals .total-for-estimated-hours .value', '15.75'
    end

    with_hidden_fields do
      get :index, params: params
      assert_response :success
      assert_select 'tr#issue-1 td.estimated_hours', ''
      assert_select 'tr#issue-4 td.estimated_hours', '3.25'
      assert_select '.query-totals .total-for-estimated-hours .value', '3.25'
      assert_select '.query-totals .total-for-estimated-remaining-hours .value', '3.25'
      assert_equal %w(0.00 3.25), css_select('tr.group .total-for-estimated-hours .value').map(&:text).sort
    end
  end

  def test_total_estimated_time_should_not_count_subtasks_where_it_is_hidden
    with_settings(cross_project_subtasks: 'system') do
      parent = Issue.find(4)
      Issue.find(1).update_columns(parent_id: parent.id, root_id: parent.id, lft: 2, rgt: 3)
      parent.update_columns(lft: 1, rgt: 4, root_id: parent.id)

      get :index, params: list_params(format: 'csv')
      assert_equal '15.75', csv_rows['4']['Total estimated time']

      with_hidden_fields do
        get :index, params: list_params(format: 'csv')
        assert_equal '3.25', csv_rows['4']['Total estimated time']
        get :index, params: list_params
        assert_select 'tr#issue-4 td.total_estimated_hours', '3.25'
        get :index, params: list_params(format: 'pdf')
        assert_not_includes pdf_text, '15.75'
      end
    end
  end

  # core sums the subtasks of every parent in the list
  def test_total_estimated_time_should_take_as_many_sums_as_core
    parents = Array.new(4) do
      Issue.generate!(project_id: 2, estimated_hours: 2).tap do |parent|
        2.times { Issue.generate!(project_id: 2, parent_issue_id: parent.id, estimated_hours: 1) }
      end
    end
    sums = [[], HIDDEN].map do |fields|
      with_hidden_fields(fields) do
        queries = []
        counter = ->(*, payload) { queries << payload[:sql] if payload[:sql].start_with?('SELECT SUM') && !payload[:cached] }
        ActiveSupport::Notifications.subscribed(counter, 'sql.active_record') do
          get :index, params: list_params(format: 'csv', v: { issue_id: [parents.map(&:id).join(',')] })
        end
        assert_equal ['4.00'] * 4, csv_rows.values.pluck('Total estimated time')
        queries.size
      end
    end
    assert_equal [4, 4], sums
  end

  def test_admin_should_export_every_field
    @request.session[:user_id] = 1
    with_hidden_fields do
      get :index, params: list_params(format: 'csv')
      assert_equal VALUES, csv_rows['1'].fields[2..]
    end
  end

  def test_non_member_and_anonymous_should_export_without_the_fields_hidden_for_their_role
    User.find(9).update_columns(language: 'en')
    [[9, Role.non_member], [nil, Role.anonymous]].each do |user_id, role|
      @request.session[:user_id] = user_id
      with_hidden_fields(HIDDEN, [role.id.to_s]) do
        get :index, params: list_params(format: 'csv')
        row = csv_rows['1'].to_h
        assert_equal 'Cannot print recipes', row['Subject']
        assert_equal %w(# Subject), row.compact_blank.keys, role.name

        get :index, params: list_params(t: %w(estimated_hours))
        assert_select '.query-totals .total-for-estimated-hours .value', '0.00'
      end
    end
  end
end
