class CheckAddressCoordinates < ActiveRecord::Migration[8.1]
  # An import could store a coordinate that can't be on Earth, like infinity,
  # which broke distances on the printout. Those become unknown, and the
  # database refuses new ones. Postgres sorts NaN above every number, so the
  # same range check catches it.
  def up
    execute "UPDATE addresses SET lat = NULL WHERE lat NOT BETWEEN -90 AND 90"
    execute "UPDATE addresses SET lng = NULL WHERE lng NOT BETWEEN -180 AND 180"
    add_check_constraint :addresses, "lat BETWEEN -90 AND 90", name: "addresses_lat_on_earth"
    add_check_constraint :addresses, "lng BETWEEN -180 AND 180", name: "addresses_lng_on_earth"
  end

  def down
    remove_check_constraint :addresses, name: "addresses_lng_on_earth"
    remove_check_constraint :addresses, name: "addresses_lat_on_earth"
  end
end
