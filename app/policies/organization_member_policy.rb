# frozen_string_literal: true

# Admins see and edit every record. A member sees and edits the records of
# their own organization, and nothing else.
class OrganizationMemberPolicy < ApplicationPolicy
  def index?
    admin? || member?
  end

  def show?
    admin? || user&.member_of?(record) || false
  end

  def update?
    show?
  end

  class Scope < ApplicationPolicy::Scope
    def resolve
      if user&.admin?
        scope.all
      elsif user&.member?
        scope.where(organization_column => user.organization_id)
      else
        scope.none
      end
    end

    private

    # The column naming the organization a record belongs to.
    def organization_column
      :organization_id
    end
  end
end
