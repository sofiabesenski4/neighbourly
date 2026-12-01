class AddRemovedAtToServices < ActiveRecord::Migration[8.1]
  def change
    # A moderator removes a service on purpose, after accepting a report. It
    # stays out of chat and off printouts until someone confirms its details
    # again through the services form.
    add_column :services, :removed_at, :datetime
  end
end
