# frozen_string_literal: true

# Anyone, signed in or not, can report a document. Only admins read and
# resolve reports.
class ReportPolicy < AdminOnlyPolicy
  admins_may :index, :update

  def create?
    true
  end
end
