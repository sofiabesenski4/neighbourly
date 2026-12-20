# frozen_string_literal: true

class DocumentPolicy < AdminOnlyPolicy
  admins_may :index, :show, :create, :update, :destroy

  class Scope < AdminOnlyPolicy::Scope
    def resolve
      super.joins(:source).where(sources: {source_type: "form"})
    end
  end
end
