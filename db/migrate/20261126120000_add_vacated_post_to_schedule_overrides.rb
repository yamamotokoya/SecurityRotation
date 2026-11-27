# 時間割のマスの変更(休憩にする・必要な時間の配置場所へ回す。ScheduleOverride の先頭)で、その人が抜けて空いた配置場所。
# 時間割を作るときに書く。表で「空き(人が足りません)」ではなく「（休憩で空き）」と出すために使う
class AddVacatedPostToScheduleOverrides < ActiveRecord::Migration[8.1]
  def up
    add_column :schedule_overrides, :vacated_post_id, :integer
  end

  def down
    remove_column :schedule_overrides, :vacated_post_id
  end
end
