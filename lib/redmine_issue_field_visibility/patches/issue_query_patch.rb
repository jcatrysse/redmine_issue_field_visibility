require_dependency 'issue_query'

module RedmineIssueFieldVisibility
  module Patches
    # Prepended, see ApplicationControllerPatch.
    module IssueQueryPatch
      # The filters that use the value of a hideable field.
      FILTERS = RedmineIssueFieldVisibility::HIDEABLE_CORE_FIELDS.index_by(&:itself).merge(
        'member_of_group' => 'assigned_to_id',
        'assigned_to_role' => 'assigned_to_id',
        'fixed_version.due_date' => 'fixed_version_id',
        'fixed_version.status' => 'fixed_version_id'
      ).freeze

      FILTERS.each do |filter, hideable|
        method = "sql_for_#{filter.tr('.', '_')}_field"
        define_method(method) do |field, operator, value|
          sql =
            if defined?(super)
              super(field, operator, value)
            else
              sql_for_field(field, operator, value, queried_table_name, field)
            end
          RedmineIssueFieldVisibility.limit_filter(sql, operator, hideable)
        end
      end

      def initialize_available_filters
        super

        @available_filters.delete_if { |filter, _| hidden_core_fields.include?(filtered_field(filter)) }
      end

      # Leaves out the issues whose group is hidden, like Redmine does when
      # grouping by a custom field.
      def statement
        column = group_by_column
        field = RedmineIssueFieldVisibility::HIDEABLE_CORE_FIELDS.detect { |name| name.delete_suffix('_id') == column.name.to_s } if column
        visible = RedmineIssueFieldVisibility.visibility_by_project_condition(field) if field
        [super, visible].compact_blank.join(' AND ').presence
      end

      def available_columns
        return @available_columns if @available_columns

        @available_columns = super.reject do |col|
          hidden_core_fields.include?(col.name.to_s) || hidden_core_fields.include?("#{col.name}_id")
          end
      end

      # The totals leave out the issues of projects where estimated time is
      # hidden for the user, like the rows of the list.
      def total_for_estimated_hours(scope)
        super(RedmineIssueFieldVisibility.without_hidden_issues(scope, 'estimated_hours'))
      end

      def total_for_estimated_remaining_hours(scope)
        super(RedmineIssueFieldVisibility.without_hidden_issues(scope, 'estimated_hours'))
      end

      def hidden_core_fields
        @hidden_core_fields ||= begin
                                  fields = RedmineIssueFieldVisibility.hidden_core_fields(
                                    User.current, project
                                  )
                                  if fields.include?("estimated_hours")
                                    fields << "total_estimated_hours"
                                    # column and total since Redmine 6
                                    fields << "estimated_remaining_hours"
                                  end
                                  fields
                                end
      end

      private

      # The filters on the custom fields of the assignee and the target version
      # depend on those fields too.
      def filtered_field(filter)
        FILTERS[filter] || filter[/\A(assigned_to|fixed_version)\.cf_\d+\z/, 1]&.concat('_id')
      end

      def sql_for_custom_field(field, operator, *args)
        hideable = filtered_field(field)
        hideable ? RedmineIssueFieldVisibility.limit_filter(super, operator, hideable) : super
      end
    end
  end
end

IssueQuery.prepend(RedmineIssueFieldVisibility::Patches::IssueQueryPatch)
