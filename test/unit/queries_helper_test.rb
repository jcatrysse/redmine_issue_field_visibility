# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# Lists outside of the issues controller (My page, lists of other plugins)
# call the same helpers with the columns of an issue query.
class RedmineIssueFieldVisibilityQueriesHelperTest < Redmine::HelperTest
  include QueriesHelper

  fixtures :projects, :users, :roles, :members, :member_roles, :trackers, :issues,
           :projects_trackers, :enabled_modules, :issue_statuses, :enumerations, :time_entries

  # not a setup block: Redmine::HelperTest#setup resets User.current after those
  def setup
    super
    Setting.clear_cache
    set_language_if_valid 'en'
    Issue.where(id: [1, 4]).update_all(estimated_hours: 12.5, done_ratio: 0, assigned_to_id: 3)
    User.current = User.find(2)
  end

  def cells(method, issue_id)
    names = [:assigned_to, :estimated_hours, :estimated_remaining_hours, :total_estimated_hours]
    IssueQuery.new.available_columns.select { |c| names.include?(c.name) }.
      to_h { |c| [c.name, strip_tags(send(method, c, Issue.find(issue_id)).to_s)] }
  end

  [:csv_content, :column_content].each do |method|
    test "#{method} leaves out the fields hidden in the project of the issue" do
      hidden = { 'hiddenfields' => { '1' => { 'estimated_hours' => '1', 'assigned_to_id' => '1' } } }
      with_settings(timespan_format: 'decimal', plugin_redmine_issue_field_visibility: hidden) do
        assert_equal ['', '', '', ''], cells(method, 1).values
        assert_equal ['Dave Lopper', '12.50', '12.50', '12.50'], cells(method, 4).values
      end
    end
  end

  test "csv_content keeps the columns of other objects" do
    entry = TimeEntry.find(1)
    hidden = { 'hiddenfields' => { '1' => { 'estimated_hours' => '1' } } }
    with_settings(plugin_redmine_issue_field_visibility: hidden) do
      column = TimeEntryQuery.available_columns.detect { |c| c.name == :hours }
      assert_equal '4.25', csv_content(column, entry)
    end
  end
end
