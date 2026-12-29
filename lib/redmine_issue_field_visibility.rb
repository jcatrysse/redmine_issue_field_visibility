module RedmineIssueFieldVisibility

  # done_ratio makes trouble if nil'd in issue patch (validation, calculation)
  # parent_issue_id doesn't make much sense
  HIDEABLE_CORE_FIELDS = Tracker::CORE_FIELDS - %w(done_ratio parent_issue_id)

  # The priority follows from these fields of redmine_itil_priority, so they are
  # hidden with it.
  ITIL_PRIORITY_FIELDS = %w(impact_id urgency_id itil_priority_linked).freeze

  # The hidden fields of a user per project, remembered within one request:
  # ActiveSupport::CurrentAttributes is reset by Rails around every request and
  # job. The key is the memberships association of the user object at hand, so
  # nothing is shared between users, or kept once the user is loaded again or
  # reloaded; a change of the plugin settings starts anew.
  class HiddenFieldsMemo < ActiveSupport::CurrentAttributes
    attribute :settings, :fields, :memberships

    def self.remember(user, project_id)
      current = Setting.plugin_redmine_issue_field_visibility
      unless fields && settings.equal?(current)
        self.settings = current
        self.fields = {}.compare_by_identity
      end
      by_project = (fields[user.association(:memberships)] ||= {})
      by_project[project_id] ||= yield
    end

    # user.roles_for_project(project). From the second project on, the memberships
    # of the user are loaded at once instead of one per project; the first is left
    # to Redmine, as a mail asks many users about one project.
    def self.roles_for(user, project)
      self.memberships ||= {}.compare_by_identity
      key = user.association(:memberships)
      first = (memberships[key] ||= project.id)
      return user.roles_for_project(project) if first == project.id || project.archived?

      memberships[key] = user.memberships.preload(:roles).index_by(&:project_id) unless first.is_a?(Hash)
      membership = memberships[key][project.id]
      membership ? membership.roles.to_a : user.roles_for_project(project)
    end
  end

  # Inside the block the issue readers of the core fields hidden for the
  # current user answer nil. Used while issue data is rendered for a user (API
  # responses, webhook payloads), not around Redmine's own calculations, which
  # need the real values.
  def self.hide_values
    hiding = Thread.current[:redmine_issue_field_visibility_hide_values]
    Thread.current[:redmine_issue_field_visibility_hide_values] = true
    yield
  ensure
    Thread.current[:redmine_issue_field_visibility_hide_values] = hiding
  end

  def self.hide_values?
    Thread.current[:redmine_issue_field_visibility_hide_values] == true
  end

  def self.hidden_core_fields(user = User.current, project = nil)
    return [] if user.admin?
    if (fields_by_role = Setting.plugin_redmine_issue_field_visibility['hiddenfields'])
      roles = if project
        HiddenFieldsMemo.roles_for(user, project)
      else
        user.memberships.preload(:roles).map(&:roles).flatten.uniq
      end

      # get the list of hidden fields for each role
      hidden_field_lists = roles.map do |role|
        if (hidden_fields = fields_by_role[role.id.to_s])
          hidden_fields.map do |field_name, value|
            field_name if value.to_s == '1'
          end
        else
          []
        end.compact
      end

      # we now have the lists of hidden fields per role. the intersection of
      # these is the list of fields to hide
      result = hidden_field_lists.shift
      hidden_field_lists.each do |list|
        result &= list
      end

      result ||= []
      result |= ITIL_PRIORITY_FIELDS if result.include?('priority_id') && Redmine::Plugin.installed?(:redmine_itil_priority)
      result
    else
      []
    end
  end

  # The issues of the scope in projects where the field is not hidden for the
  # user, for sums over several projects.
  def self.without_hidden_issues(scope, field, user = User.current)
    condition = visibility_by_project_condition(field, user)
    condition ? scope.where(condition) : scope
  end

  # The SQL condition that is true in projects where the field is not hidden
  # for the user, nil if there is nothing to leave out. Decides per role, not
  # per project: a project hides what every role of the user in it hides.
  def self.visibility_by_project_condition(field, user = User.current, project_key = "#{Issue.table_name}.project_id")
    return if user.admin?

    fields_by_role = Setting.plugin_redmine_issue_field_visibility['hiddenfields'] || {}
    hides = lambda do |role|
      fields = fields_by_role[role.id.to_s]
      fields.present? && fields[field].to_s == '1'
    end
    projects_by_role = user.project_ids_by_role
    shown = projects_by_role.reject { |role, _| hides.call(role) }.values.flatten

    # every other project gives the user the builtin role
    if hides.call(user.builtin_role)
      shown.any? ? "#{project_key} IN (#{shown.uniq.join(',')})" : '1=0'
    else
      hidden = projects_by_role.values.flatten.uniq - shown
      "#{project_key} NOT IN (#{hidden.join(',')})" if hidden.any?
    end
  end

  # Limits the SQL of a query filter on the field, like Redmine does for a
  # custom field the user may not see: an issue whose field is hidden matches
  # "is not" and nothing else, whatever its value is.
  def self.limit_filter(sql, operator, field, project_key = "#{Issue.table_name}.project_id")
    visible = visibility_by_project_condition(field, User.current, project_key)
    return sql if sql.blank? || visible.nil?

    operator == '!' ? "(NOT (#{visible}) OR (#{sql}))" : "((#{visible}) AND (#{sql}))"
  end

  # The same for the SQL a query sorts by: an issue whose field is hidden sorts
  # as an issue without a value.
  def self.limit_sort(sortable, field, project_key = "#{Issue.table_name}.project_id")
    visible = visibility_by_project_condition(field, User.current, project_key)
    return sortable if sortable.blank? || visible.nil?

    Array(sortable).map do |sql|
      order = sql[/ (asc|desc)\z/i].to_s
      "CASE WHEN #{visible} THEN #{sql.delete_suffix(order)} END#{order}"
    end
  end
end
