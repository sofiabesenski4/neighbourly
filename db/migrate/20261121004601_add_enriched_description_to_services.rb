class AddEnrichedDescriptionToServices < ActiveRecord::Migration[8.1]
  def change
    # The model's plain-language description of the service, and its
    # embedding, which is how chat finds the service.
    add_column :services, :enriched_description, :text
    add_column :services, :embedding, :vector, limit: 1536
  end
end
