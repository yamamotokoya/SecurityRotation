# ローテーションの回り方の「配置場所は固定」(rotation_style = stay)は、画面の選択肢から外した
# (2026-11-21 作り手の決め: 持ち場が動かないものはローテーションとして扱わない)。
# 残っているローテーションも「交代しながら回る」(rotate)に切り替え、休憩回しの共有(SharedReliefScheduler)に入れる。
# 本番で stay のローテーションは0件だった。戻しても、どれが stay だったかは分からないので、down では何もしない
class StopStayRotationStyle < ActiveRecord::Migration[8.1]
  def up
    execute "UPDATE rotation_groups SET rotation_style = 0 WHERE rotation_style = 1"
  end

  def down
    # どのローテーションが stay だったかは残していないので、戻さない
  end
end
