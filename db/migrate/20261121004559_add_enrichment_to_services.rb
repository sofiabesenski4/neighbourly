class AddEnrichmentToServices < ActiveRecord::Migration[8.1]
  def change
    # Enrichment fills in a service's blank details, so it is tracked on the
    # service rather than on the row it was read from.
    add_column :services, :enrichment_requested, :boolean, default: false, null: false
    add_column :services, :enriched_at, :datetime
  end
end
