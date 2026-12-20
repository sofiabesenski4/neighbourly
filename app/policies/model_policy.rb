# frozen_string_literal: true

class ModelPolicy < AdminOnlyPolicy
  admins_may :index, :show, :refresh
end
