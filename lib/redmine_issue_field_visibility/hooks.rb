# frozen_string_literal: true

module RedmineIssueFieldVisibility
  # Other plugins are only known once all of them are loaded.
  class Hooks < Redmine::Hook::Listener
    def after_plugins_loaded(_context = {})
      Patches::AgilePatch.apply if Redmine::Plugin.installed?(:redmine_agile)
      return unless Redmine::Plugin.installed?(:redmine_itil_priority)

      ITIL_PRIORITY_FIELDS.each { |field| Patches::IssuePatch.hide_values_of(field) }
    end
  end
end
