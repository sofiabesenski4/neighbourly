class CreateServiceDocuments < ActiveRecord::Migration[8.1]
  def change
    # Every service is backed by the documents its details came from. One link
    # per service is current. The rest are the versions before it, kept as a
    # paper trail.
    create_table :service_documents do |t|
      t.references :service, null: false, foreign_key: {on_delete: :cascade}
      t.references :document, null: false, foreign_key: {on_delete: :cascade}
      t.boolean :current, null: false, default: false
      t.references :submitted_by, foreign_key: {to_table: :users, on_delete: :nullify}
      t.string :submitted_via, null: false
      t.datetime :superseded_at
      t.timestamps
    end
    add_index :service_documents, :service_id, unique: true, where: "current", name: "index_service_documents_on_current_service"

    remove_reference :services, :document, foreign_key: {on_delete: :nullify}, index: {unique: true}
    # A changed row is a new version, so one row of a source can have several documents.
    remove_index :documents, [:source_id, :external_id], unique: true
    add_index :documents, [:source_id, :external_id]
  end
end
