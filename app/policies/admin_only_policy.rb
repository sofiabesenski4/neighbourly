# frozen_string_literal: true

# Admins run the site's back office: imports, documents, accounts, models and
# reports. Each policy names the actions it offers to admins. Any action it
# leaves out stays closed to everyone, admins included.
class AdminOnlyPolicy < ApplicationPolicy
  def self.admins_may(*actions)
    actions.each { |action| define_method(:"#{action}?") { admin? } }
  end

  class Scope < ApplicationPolicy::Scope
    def resolve
      user&.admin? ? scope.all : scope.none
    end
  end
end
