class MoveConfirmationsToServiceDocuments < ActiveRecord::Migration[8.1]
  def change
    # A sign-off vouches for one version of a service's details, so it is
    # kept on the link to that version's document.
    add_column :service_documents, :confirmed_at, :datetime
    add_reference :service_documents, :confirmed_by, foreign_key: {to_table: :users, on_delete: :nullify}
    add_column :service_documents, :confirmation_method, :string

    remove_reference :services, :confirmed_by, foreign_key: {to_table: :users, on_delete: :nullify}, index: true
    remove_column :services, :confirmed_at, :datetime
    remove_column :services, :confirmation_method, :string
  end
end
