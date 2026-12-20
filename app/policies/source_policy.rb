# frozen_string_literal: true

class SourcePolicy < AdminOnlyPolicy
  admins_may :index, :show, :create, :destroy
end
