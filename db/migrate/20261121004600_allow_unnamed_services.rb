class AllowUnnamedServices < ActiveRecord::Migration[8.1]
  def change
    # An imported row with no name column waits for enrichment to name it.
    change_column_null :services, :name, true
  end
end
