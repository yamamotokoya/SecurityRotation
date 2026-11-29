# 現場の始業・終業(Site の先頭)。空の現場は、今までどおり 8:00〜17:00 でローテーションを作る
class AddHoursToSites < ActiveRecord::Migration[8.1]
  def change
    add_column :sites, :start_time, :time
    add_column :sites, :end_time, :time
  end
end
