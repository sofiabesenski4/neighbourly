class AddDeletionRequestedAtToSources < ActiveRecord::Migration[8.1]
  def change
    # A source is deleted in the background. Until then it is marked, so it
    # isn't ingested or deleted a second time meanwhile.
    add_column :sources, :deletion_requested_at, :datetime
  end
end
