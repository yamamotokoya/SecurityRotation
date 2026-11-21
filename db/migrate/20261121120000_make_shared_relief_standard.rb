# 休憩回しの標準を「現場全体でそろえる」(Site#shared_relief 入)にする(ROADMAP 2-16 の1)。
# 新しい現場の既定値を入にし、今ある現場も入にそろえる(作り手の決め: 今ある現場はテストで使っているだけ)。
# 今ある時間割(コマ)には触れない。次に時間割を作るときから、現場全体で休憩回しを回す。
# 戻すときは、既定値を切に戻し、すべての現場を「ローテーションの中だけ」(切)に戻す
# (このマイグレーションの前に入にしていた現場も切になる。必要なら現場の設定で入にし直す)。
class MakeSharedReliefStandard < ActiveRecord::Migration[8.1]
  class MigrationSite < ActiveRecord::Base
    self.table_name = "sites"
  end

  def up
    change_column_default :sites, :shared_relief, from: false, to: true
    MigrationSite.reset_column_information
    MigrationSite.where(shared_relief: false).update_all(shared_relief: true)
  end

  def down
    change_column_default :sites, :shared_relief, from: true, to: false
    MigrationSite.reset_column_information
    MigrationSite.where(shared_relief: true).update_all(shared_relief: false)
  end
end
