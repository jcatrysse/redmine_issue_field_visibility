# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# User 2 has role 1 in project 1, where the fields are hidden, and role 2 in
# project 2, where they are not.
class RedmineIssueFieldVisibilityJournalsControllerTest < Redmine::ControllerTest
  tests JournalsController

  fixtures :projects, :users, :email_addresses, :roles, :members, :member_roles,
           :issues, :issue_statuses, :trackers, :projects_trackers, :enabled_modules,
           :enumerations, :journals, :journal_details, :custom_fields,
           :custom_fields_projects, :custom_fields_trackers, :custom_values

  setup do
    Setting.clear_cache
    Issue.find(1).update_columns(description: 'Zeppelin in project 1')
    Issue.find(4).update_columns(description: 'Zeppelin in project 2')
    @request.session[:user_id] = 2
  end

  def with_hidden(*fields, &)
    hidden = { 'hiddenfields' => { '1' => fields.index_with('1') } }
    with_settings(plugin_redmine_issue_field_visibility: hidden, &)
  end

  def change(field, old_value, value, issue_id: 1)
    journal = Journal.create!(journalized: Issue.find(issue_id), user_id: 1)
    journal.details.create!(property: 'attr', prop_key: field, old_value: old_value, value: value)
  end

  test "an issue is not quoted when its description is hidden" do
    with_hidden do
      post :new, params: { id: 1 }, xhr: true
      assert_response :success
      assert_includes response.body, 'Zeppelin in project 1'
    end

    with_hidden 'description' do
      post :new, params: { id: 1 }, xhr: true
      assert_response :forbidden
      assert_not_includes response.body, 'Zeppelin'

      post :new, params: { id: 1, quote: 'part of it' }, xhr: true
      assert_response :forbidden

      post :new, params: { id: 4 }, xhr: true
      assert_response :success
      assert_includes response.body, 'Zeppelin in project 2'
    end
  end

  test "a note is quoted when the description is hidden" do
    with_hidden 'description' do
      post :new, params: { id: 1, journal_id: 2 }, xhr: true
      assert_response :success
      assert_includes response.body, 'Some notes with Redmine links'
    end
  end

  test "an issue is quoted when another field is hidden" do
    with_hidden 'due_date' do
      post :new, params: { id: 1 }, xhr: true
      assert_response :success
      assert_includes response.body, 'Zeppelin in project 1'
    end
  end

  test "the change of a hidden field has no diff" do
    description = change('description', 'Old zeppelin', 'New zeppelin')
    due_date = change('due_date', '2031-05-17', '2031-06-18')

    with_hidden do
      get :diff, params: { id: description.journal_id }
      assert_response :success
      assert_includes response.body, 'Old'
    end

    with_hidden 'description', 'due_date' do
      [{ id: description.journal_id },
       { id: description.journal_id, detail_id: description.id },
       { id: due_date.journal_id, detail_id: due_date.id }].each do |params|
        get :diff, params: params
        assert_response :forbidden
        assert_no_match(/zeppelin|2031-0/, response.body)
      end
    end
  end

  test "the change of a field that is not hidden keeps its diff" do
    hidden_elsewhere = change('description', 'Old zeppelin', 'New zeppelin', issue_id: 4)
    custom = Journal.create!(journalized: Issue.find(1), user_id: 1).details.
               create!(property: 'cf', prop_key: '2', old_value: 'Old text', value: 'New text')

    with_hidden 'description' do
      get :diff, params: { id: hidden_elsewhere.journal_id }
      assert_response :success
      get :diff, params: { id: custom.journal_id, detail_id: custom.id }
      assert_response :success
    end
  end
end
