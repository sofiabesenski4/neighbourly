# Add your own tasks in files placed in lib/tasks ending in .rake,
# for example lib/tasks/capistrano.rake, and they will automatically be available to Rake.

require_relative "config/application"

Rails.application.load_tasks

# Knapsack lives in the test group, so production has no knapsack tasks.
begin
  require "knapsack"
  Knapsack.load_tasks
rescue LoadError
end
