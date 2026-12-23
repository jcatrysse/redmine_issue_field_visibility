# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# User 2 has role 1 in project 1, where the description is hidden, and role 2 in
# project 2, where it is not.
class RedmineIssueFieldVisibilityHiddenDescriptionTest < Redmine::IntegrationTest
  fixtures :projects, :users, :email_addresses, :roles, :members, :member_roles,
           :issues, :issue_statuses, :trackers, :projects_trackers, :enabled_modules,
           :enumerations, :custom_fields, :custom_values, :custom_fields_projects,
           :custom_fields_trackers, :journals, :journal_details, :attachments

  HIDDEN_TEXT = 'Zeppelin of the hidden issue'
  VISIBLE_TEXT = 'Zeppelin of the visible issue'

  setup do
    Setting.clear_cache
    Issue.find(1).update_columns(description: HIDDEN_TEXT, created_on: 1.hour.ago)
    Issue.find(4).update_columns(description: VISIBLE_TEXT, created_on: 1.hour.ago)
    log_user('jsmith', 'jsmith')
  end

  def with_hidden_description(roles = %w(1), &)
    hidden = { 'hiddenfields' => roles.index_with { { 'description' => '1' } } }
    with_settings(plugin_redmine_issue_field_visibility: hidden, rest_api_enabled: '1', feeds_limit: '100', &)
  end

  # an API request does not use the session
  def get_as_user(path)
    get path, headers: credentials('jsmith')
    assert_response :success
  end

  test "activity page and feed leave out the description hidden in the project of the issue" do
    ['/activity?show_issues=1', '/activity.atom?show_issues=1'].each do |path|
      with_hidden_description([]) do
        get_as_user path
        assert_includes response.body, HIDDEN_TEXT, path
      end

      with_hidden_description do
        get_as_user path
        assert_not_includes response.body, HIDDEN_TEXT, path
        assert_includes response.body, VISIBLE_TEXT, path
        assert_includes response.body, 'Cannot print recipes', path
      end
    end
  end

  test "search results leave out the description hidden in the project of the issue" do
    ['/search?issues=1&q=print', '/search.json?issues=1&q=print'].each do |path|
      with_hidden_description([]) do
        get_as_user path
        assert_match(/Zeppelin.* of the hidden issue/, response.body, path)
      end

      with_hidden_description do
        get_as_user path
        assert_includes response.body, path.include?('json') ? 'Cannot print recipes' : 'Cannot <span class="highlight token-0">print</span> recipes'
        assert_not_includes response.body, 'Zeppelin', path
      end
    end
  end

  def found(query)
    get_as_user "/search.json?issues=1&q=#{query}"
    response.parsed_body['results'].pluck('id').sort
  end

  test "search does not find an issue by its hidden description" do
    with_hidden_description([]) { assert_equal [1, 4], found('zeppelin') }

    with_hidden_description do
      assert_equal [4], found('zeppelin')
      assert_includes found('recipes+print'), 1
      assert_empty found('zeppelin+recipes')
      get '/search?issues=1&q=zeppelin'
      assert_select '#search-results dt', 1
    end

    with_hidden_description(['1', '2', Role.non_member.id.to_s]) { assert_empty found('zeppelin') }
  end

  test "the issue filter any searchable does not find an issue by its hidden description" do
    path = '/issues.json?set_filter=1&f[]=any_searchable&op[any_searchable]=~&v[any_searchable][]=zeppelin'
    [[[], [1, 4]], [%w(1), [4]]].each do |roles, ids|
      with_hidden_description(roles) do
        get_as_user path
        assert_equal ids, response.parsed_body['issues'].pluck('id').sort
      end
    end
  end

  test "activity and search do not look up roles per issue" do
    with_hidden_description do
      %w(/activity?show_issues=1 /activity.atom?show_issues=1 /search?issues=1&q=print).each do |path|
        sizes = [0, 0, 8].map do |extra|
          extra.times { |i| Issue.generate!(project_id: i.even? ? 1 : 2, subject: "print #{i}", author_id: 2) }
          queries = []
          counter = ->(*, payload) { queries << payload[:sql] if /\b(members|member_roles|roles|settings)\b/.match?(payload[:sql]) }
          ActiveSupport::Notifications.subscribed(counter, 'sql.active_record') { get_as_user path }
          queries.size
        end
        # the first request warms the caches
        assert_equal sizes[1], sizes[2], path
      end
    end
  end
end
