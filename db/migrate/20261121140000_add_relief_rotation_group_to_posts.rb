# 交代ありの配置ごとの「休憩に入る休憩回し」(ROADMAP 2-16 の2。Post の先頭)。
# 空は「現場全体」(今までどおり)。足すだけなので、今の時間割の計算は変わらない。
# ローテーションを消したら空に戻す(on_delete: :nullify。モデルでも RotationGroup の relief_posts で空にする)
class AddReliefRotationGroupToPosts < ActiveRecord::Migration[8.1]
  def change
    add_reference :posts, :relief_rotation_group, null: true, foreign_key: { to_table: :rotation_groups, on_delete: :nullify }
  end
end
