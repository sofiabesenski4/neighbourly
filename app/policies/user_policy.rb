# frozen_string_literal: true

class UserPolicy < AdminOnlyPolicy
  admins_may :index, :show, :update, :destroy
end
