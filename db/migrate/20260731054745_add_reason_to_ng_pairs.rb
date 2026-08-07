class AddReasonToNgPairs < ActiveRecord::Migration[8.1]
  def change
    add_column :ng_pairs, :reason, :string
  end
end
