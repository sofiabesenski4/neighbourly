class AllowOneFormEntriesSource < ActiveRecord::Migration[8.1]
  def change
    # Form Entries holds every form and AI version. AI fills in services side
    # by side, so each would otherwise make its own.
    add_index :sources, :source_type, unique: true, where: "source_type = 'form'", name: "index_sources_on_one_form_entries"
  end
end
