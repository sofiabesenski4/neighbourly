# frozen_string_literal: true

# Admins manage every organization. A member sees and edits their own, and
# nothing else. Only admins add or delete organizations.
class OrganizationPolicy < OrganizationMemberPolicy
  def create?
    admin?
  end

  def destroy?
    admin?
  end

  class Scope < OrganizationMemberPolicy::Scope
    private

    def organization_column
      :id
    end
  end
end
