# frozen_string_literal: true

class AdminPolicy < AdminOnlyPolicy
  admins_may :index
end
