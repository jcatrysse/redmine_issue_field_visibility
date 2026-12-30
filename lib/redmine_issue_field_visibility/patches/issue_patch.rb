module RedmineIssueFieldVisibility
  module Patches
    # Prepended, see ApplicationControllerPatch.
    module IssuePatch
      # Attribute, query (description?) and association readers of the
      # hideable fields answer nil inside RedmineIssueFieldVisibility.hide_values.
      # Being prepended, they wrap the readers Rails generates after the plugin
      # is loaded as well as the ones Issue defines itself.
      def self.hide_values_of(field)
        readers = [field, "#{field}?"]
        readers << field.sub(/_id\z/, '') if field.end_with?('_id')
        readers.each do |reader|
          define_method(reader) do
            super() unless hidden_core_field_value?(field)
          end
        end
      end
      RedmineIssueFieldVisibility::HIDEABLE_CORE_FIELDS.each { |field| hide_values_of(field) }

      def disabled_core_fields
        (super + hidden_core_fields).tap do |fields|
          fields.uniq!
        end
      end

      def hidden_core_field?(name)
        name = 'estimated_hours' if %w(total_estimated_hours estimated_remaining_hours).include?(name.to_s)
        hidden_core_fields.include?(name.to_s) or
          hidden_core_fields.include?("#{name}_id")
      end

      # Cached per user and project. Issue#reload is not patched to clear the
      # cache: the redmineup gem (redmineup_tags) sets up an alias_method chain
      # on it after this plugin is loaded, which recurses into a prepended
      # reload. A reload does not change the settings or the user's roles; a
      # changed project gets its own cache entry. The issues of one project share
      # the answer within a request, so the project is not loaded for each of them.
      def hidden_core_fields
        user = @user_for_hidden_core_fields || User.current
        @hidden_core_fields ||= {}
        @hidden_core_fields[[user, project_id]] ||=
          if project_id
            RedmineIssueFieldVisibility::HiddenFieldsMemo.remember(user, project_id) do
              RedmineIssueFieldVisibility.hidden_core_fields user, project
            end
          else
            RedmineIssueFieldVisibility.hidden_core_fields user, project
          end
      end

      def with_hidden_core_fields_for_user(user, &block)
        @user_for_hidden_core_fields = user
        yield
      ensure
        @user_for_hidden_core_fields = nil
      end

      def hidden_core_field_value?(field)
        RedmineIssueFieldVisibility.hide_values? && hidden_core_fields.include?(field)
      end

      # Leaves out the subtasks in projects where estimated time is hidden. Kept
      # per user, apart from the total core remembers.
      def total_estimated_hours
        return super unless RedmineIssueFieldVisibility.hide_values?
        return if hidden_core_field_value?('estimated_hours')
        return super if leaf?

        subtasks = self_and_descendants.visible
        shown = RedmineIssueFieldVisibility.without_hidden_issues(subtasks, 'estimated_hours')
        return super if shown.equal?(subtasks)

        @shown_total_estimated_hours ||= {}
        @shown_total_estimated_hours[User.current.id] ||= shown.sum(:estimated_hours)
      end

      # The priority, overdue and assignee classes of links and rows.
      def css_classes(*args)
        RedmineIssueFieldVisibility.hide_values { super }
      end

      # Activity page and feed, search results.
      def event_description
        super unless hidden_core_field?('description')
      end

      def estimated_remaining_hours
        super unless hidden_core_field_value?('estimated_hours')
      end

      # webhooks, Redmine 7. The payload is rendered from the issue API
      # template as the webhook user, so it hides what the API hides for that
      # user.
      def webhook_payload(*args)
        RedmineIssueFieldVisibility.hide_values do
          super
        end
      end

      # WARNING: if changed here change in journal_patch too
      def each_notification(users, &block)
        users.group_by do |user|
          if user.admin?
            :admin
          else
            user.roles_for_project(project).sort
          end
        end.values.each do |part|
          super(part, &block)
        end
      end

      module ClassMethods
        # The issue report of a project. Leaves out the issues of the projects
        # where the field it counts by is hidden.
        def count_and_group_by(options)
          field = reflect_on_association(options[:association]).foreign_key
          return super unless RedmineIssueFieldVisibility::HIDEABLE_CORE_FIELDS.include?(field)

          RedmineIssueFieldVisibility.without_hidden_issues(all, field).scoping { super }
        end

        private

        # Searches the description only in projects where it is not hidden, like
        # Redmine does for custom fields.
        def search_token_match_statement(column, *args)
          return super unless column == "#{table_name}.description"

          visible = RedmineIssueFieldVisibility.visibility_by_project_condition('description')
          visible ? "(#{super} AND #{visible})" : super
        end
      end
    end
  end
end

Issue.prepend(RedmineIssueFieldVisibility::Patches::IssuePatch)
Issue.singleton_class.prepend(RedmineIssueFieldVisibility::Patches::IssuePatch::ClassMethods)
