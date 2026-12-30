# Data for the end-to-end scenarios of this plugin, run by start_server.sh
# after the generic seed (.codex/e2e/seed.rb). Idempotent.
#
# Role "Reporter" (user reporter) has assignee, category, start and due
# date, estimated time and description hidden; "E2E full" (manager) none.
# The reporter may use webhooks, so a webhook owned by the reporter shows
# what a payload carries for a role with hidden fields.

admin = User.find_by!(login: 'admin')
User.current = admin
manager = User.find_by!(login: 'manager')
reporter = User.find_by!(login: 'reporter')
project = Project.find_by!(identifier: 'e2e-project')
role = Role.find_by!(name: 'Reporter')

hidden = %w(assigned_to_id category_id start_date due_date estimated_hours description)
Setting.plugin_redmine_issue_field_visibility = {
  'hiddenfields' => { role.id.to_s => hidden.index_with { '1' } }
}

role.add_permission!(:use_webhooks) unless role.permissions.include?(:use_webhooks)
Setting.webhooks_enabled = '1' if Setting.respond_to?(:webhooks_enabled=)

category = IssueCategory.find_by(project_id: project.id, name: 'E2E category') ||
           IssueCategory.create!(project: project, name: 'E2E category')

# the dates of #1 derive from its subtask
subtask = Issue.find_by!(project_id: project.id, subject: 'E2E subtask')
if subtask.start_date.nil?
  subtask.start_date = Date.today
  subtask.due_date = Date.today + 7
  subtask.save!
end

issue = Issue.find_by!(project_id: project.id, subject: 'E2E assigned issue')
issue.update_columns(category_id: category.id, description: 'Secret description of the assigned issue.')
if issue.journals.joins(:details).where(journal_details: { prop_key: 'estimated_hours' }).none?
  issue.init_journal(manager, 'Estimate revised.')
  issue.estimated_hours = 6
  issue.save!
end

[manager, reporter].each do |user|
  user.pref.update!(no_self_notified: false) if user.pref.respond_to?(:no_self_notified)
  user.update_column(:mail_notification, 'all')
end

puts "Plugin seed: #{role.name} hides #{hidden.join(' ')}; issue ##{issue.id} " \
     "#{issue.reload.estimated_hours} h, category #{category.name}"

# the feeds hold every event of the walks
Setting.feeds_limit = 100

# Users with a role per project (issue-exports.mjs): mixed and mixed-nl are
# Reporter in e2e-first and see every field in e2e-second.
first, second = %w(first second).map do |name|
  prj = Project.find_by(identifier: "e2e-#{name}") || Project.new(identifier: "e2e-#{name}", name: "E2E #{name} project")
  prj.enabled_module_names = project.enabled_module_names
  prj.trackers = Tracker.all.to_a.first(2)
  prj.save!
  prj
end
first_category = first.issue_categories.find_or_create_by!(name: 'E2E category')
full = Role.find_by!(name: 'E2E full')
Role.find_by(name: 'E2E role without members') || Role.create!(name: 'E2E role without members', permissions: [:view_issues])
Setting.cross_project_subtasks = 'system'

[%w(mixed en), %w(mixed-nl nl)].each do |login, language|
  user = User.find_by(login: login) || User.new(login: login, firstname: login.capitalize, lastname: 'E2E', mail: "#{login}@example.net")
  user.language = language
  user.password = user.password_confirmation = ENV.fetch('RMP_USER_PASSWORD', ENV.fetch('RMP_ADMIN_PASSWORD', 'Redmine7Test!'))
  user.save!(validate: false)
  [[first, role], [second, full]].each do |prj, member_role|
    Member.create!(principal: user, project: prj, roles: [member_role]) unless Member.exists?(user_id: user.id, project_id: prj.id)
  end
end

[first, second].each do |prj|
  Member.create!(principal: manager, project: prj, roles: [full]) unless Member.exists?(user_id: manager.id, project_id: prj.id)
end

leaver = User.find_by(login: 'leaver') || User.new(login: 'leaver', firstname: 'Leaver', lastname: 'E2E', mail: 'leaver@example.net')
leaver.status = User::STATUS_LOCKED
leaver.save!(validate: false)

export_issue = lambda do |prj, subject, columns|
  issue = Issue.find_by(project_id: prj.id, subject: subject) ||
          Issue.create!(project: prj, tracker: prj.trackers.first, subject: subject, author: admin,
                        priority: IssuePriority.first)
  issue.reload.update_columns(columns) # plugins may have changed lock_version
  issue
end
urgent = IssuePriority.active.last.id
export_issue.call(first, 'E2E export hidden', estimated_hours: 12.5, assigned_to_id: leaver.id, category_id: first_category.id,
                                              due_date: '2031-05-17', priority_id: urgent, description: 'Hidden export text.')
export_issue.call(second, "E2E export visible #{'with a long subject ' * 8}".strip,
                  estimated_hours: 3.25, assigned_to_id: manager.id, due_date: '2031-06-18', description: 'Visible export text.')
parent = export_issue.call(second, 'E2E export parent', estimated_hours: 2)
child = export_issue.call(first, 'E2E export subtask', estimated_hours: 40)
Issue.find(child.id).update!(parent_issue_id: parent.id) if child.reload.parent_id != parent.id

# spent time for hidden-values.mjs, the last entry without an issue
second_category = second.issue_categories.find_or_create_by!(name: 'E2E second category')
Issue.where(project_id: second.id).where('subject LIKE ?', 'E2E export visible%').update_all(category_id: second_category.id)
hidden_issue = Issue.find_by!(project_id: first.id, subject: 'E2E export hidden')
visible_issue = Issue.where(project_id: second.id).find_by!('subject LIKE ?', 'E2E export visible%')
[[first, hidden_issue, 2], [second, visible_issue, 5], [first, nil, 1]].each do |prj, issue, hours|
  next if TimeEntry.exists?(project_id: prj.id, issue_id: issue&.id, comments: 'E2E values')

  TimeEntry.create!(project: prj, issue: issue, user: manager, author: manager, hours: hours, spent_on: Date.today,
                    comments: 'E2E values', activity: TimeEntryActivity.default || TimeEntryActivity.first)
end

export_columns = %w(id project subject assigned_to category due_date estimated_hours estimated_remaining_hours total_estimated_hours)
[['E2E exports', 'E2E export'], ['E2E exports without issues', 'No such subject']].each do |name, subject|
  query = IssueQuery.find_by(name: name) || IssueQuery.new(name: name)
  query.attributes = { user: admin, visibility: Query::VISIBILITY_PUBLIC, project: nil, group_by: 'project',
                       filters: { 'subject' => { operator: '~', values: [subject] } },
                       column_names: export_columns, sort_criteria: [%w(id asc)] }
  query.totalable_names = %w(estimated_hours estimated_remaining_hours)
  query.save!
end

if defined?(IssueTodoList) && project.module_enabled?(:issue_todo_lists)
  list = IssueTodoList.find_by(title: 'E2E exports') ||
         IssueTodoList.create!(project: second, title: 'E2E exports', created_by: admin)
  list.update!(included_columns: export_columns)
  Issue.where('subject LIKE ?', 'E2E export%').order(:id).each_with_index do |issue, index|
    next if list.issue_todo_list_items.exists?(issue_id: issue.id)

    IssueTodoListItem.create!(issue_todo_list: list, issue: issue, position: index + 1)
  end
end

# Users with every field hidden in e2e-first and none in e2e-second, for
# reports-and-quotes.mjs and other-plugins.mjs.
restricted = Role.find_by(name: 'E2E restricted') || Role.new(name: 'E2E restricted')
restricted.permissions = full.permissions
restricted.issues_visibility = 'all'
restricted.save!
settings = Setting.plugin_redmine_issue_field_visibility
every_field = RedmineIssueFieldVisibility::HIDEABLE_CORE_FIELDS.index_with { '1' }
Setting.plugin_redmine_issue_field_visibility = settings.merge('hiddenfields' => settings['hiddenfields'].merge(restricted.id.to_s => every_field))
# lets them move a card on the agile board and back
steps = [IssueStatus.sorted.first, IssueStatus.sorted.second]
Tracker.find_each do |tracker|
  steps.permutation(2).each do |from, to|
    [restricted, full].each { |r| WorkflowTransition.find_or_create_by!(role: r, tracker: tracker, old_status: from, new_status: to) }
  end
end
[%w(restricted en), %w(restricted-nl nl)].each do |login, language|
  user = User.find_by(login: login) || User.new(login: login, firstname: login.capitalize, lastname: 'E2E', mail: "#{login}@example.net")
  user.language = language
  user.password = user.password_confirmation = ENV.fetch('RMP_USER_PASSWORD', ENV.fetch('RMP_ADMIN_PASSWORD', 'Redmine7Test!'))
  user.save!(validate: false)
  [[first, restricted], [second, full]].each do |prj, member_role|
    Member.create!(principal: user, project: prj, roles: [member_role]) unless Member.exists?(user_id: user.id, project_id: prj.id)
  end
end
version = Version.find_by(project_id: first.id, name: 'E2E shared') ||
          Version.create!(project: first, name: 'E2E shared', sharing: 'system')
[[first, first_category, 'hidden'], [second, second_category, 'shown']].each do |prj, issue_category, values|
  issue = export_issue.call(prj, "E2E fields #{values}",
                            estimated_hours: 7.75, assigned_to_id: manager.id, category_id: issue_category.id, fixed_version_id: version.id,
                            start_date: '2031-07-01', due_date: '2031-07-19', priority_id: urgent, description: "Quoted text, #{values}.",
                            tracker_id: prj.trackers.detect(&:is_in_roadmap?).id)
  issue.init_journal(manager, "Note on the #{values} fields.").save! if issue.journals.empty?
  if Redmine::Plugin.installed?(:redmine_itil_priority)
    prj.enable_module!(:itil_priority)
    issue.update_columns(impact_id: 3, urgency_id: 3)
  end
end
