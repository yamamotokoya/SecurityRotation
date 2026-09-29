class AddExceptionOnlyToPosts < ActiveRecord::Migration[8.1]
  def change
    add_column :posts, :exception_only, :boolean, null: false, default: false
  end
end
