class CreateServiceMessages < ActiveRecord::Migration[8.1]
  def change
    # The services found for a chat message, like document_messages for rows.
    create_table :service_messages do |t|
      t.references :service, null: false, foreign_key: {on_delete: :cascade}
      t.references :message, null: false, foreign_key: {on_delete: :cascade}
      t.timestamps
    end
  end
end
