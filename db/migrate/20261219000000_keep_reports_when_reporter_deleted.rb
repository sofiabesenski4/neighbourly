class KeepReportsWhenReporterDeleted < ActiveRecord::Migration[8.1]
  def change
    # A report outlives the account that filed it, so moderators keep it.
    remove_foreign_key :reports, :users
    add_foreign_key :reports, :users, on_delete: :nullify
  end
end
