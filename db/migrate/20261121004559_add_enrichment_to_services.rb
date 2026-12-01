class AddEnrichmentToServices < ActiveRecord::Migration[8.1]
  def change
    # AI fills in a service's blank details, so it is tracked on the service
    # rather than on the row it was read from, with who asked for it.
    add_column :services, :enrichment_requested, :boolean, default: false, null: false
    add_column :services, :enriched_at, :datetime
    add_reference :services, :enrichment_requested_by, foreign_key: {to_table: :users, on_delete: :nullify}
    # Rows are kept as they came in, so AI no longer rewrites them.
    remove_column :documents, :enriched_at, :datetime
  end
end
