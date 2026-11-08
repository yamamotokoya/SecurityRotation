# 「慣れ度スコア」(社員10点・最後の出勤の近さで1〜8点＋補正)をやめ、
# スタッフの評価 S〜D の1本にする(決め方は Staff の先頭のコメント)。
#
# 古い列(site_staffs.score_adjustment・posts.min_score)は消さずに残し、使わなくする。
# ここで足した列を消せば元に戻せる(down)。
#
# 引き継ぎ方:
# - スコア補正が +3 以上の人 → 評価 A に固定、-3 以下の人 → D に固定、それ以外・なし → 自動
#   (軽い補正で要注意人物にしないよう、はっきり付けていた人だけ固定する)
# - 目標スコア: 8点(以前の「直近7日に来た人」)ごとに「A以上が1人必要」と見る(必要人数まで)。
#   10点(以前の社員1人分)以上を求めていた配置場所は「重要な配置場所」にする
# - スタッフ一覧の既定の並び順「スコアが高い順」→「評価が高い順」
class ReplaceScoreWithGrade < ActiveRecord::Migration[8.1]
  def up
    add_column :sites, :grade_b_days, :integer, default: 30, null: false
    add_column :sites, :grade_a_days, :integer, default: 90, null: false
    add_column :sites, :grade_drop_gap_days, :integer, default: 90, null: false

    # 責任者が手で付けた評価("S"〜"D")。nil なら出勤日数で自動
    add_column :site_staffs, :grade_override, :string

    add_column :posts, :important, :boolean, default: false, null: false
    add_column :posts, :min_a_count, :integer, default: 0, null: false

    execute "UPDATE site_staffs SET grade_override = 'A' WHERE score_adjustment >= 3"
    execute "UPDATE site_staffs SET grade_override = 'D' WHERE score_adjustment <= -3"

    execute <<~SQL
      UPDATE posts SET min_a_count =
        MIN(MAX(COALESCE(required_count, 1), 1), COALESCE(min_score, 0) / 8)
      WHERE COALESCE(min_score, 0) >= 8
    SQL
    execute "UPDATE posts SET important = 1 WHERE COALESCE(min_score, 0) >= 10"

    execute "UPDATE sites SET staff_sort = 'grade' WHERE staff_sort = 'score'"
  end

  def down
    execute "UPDATE sites SET staff_sort = 'score' WHERE staff_sort = 'grade'"

    remove_column :posts, :min_a_count
    remove_column :posts, :important
    remove_column :site_staffs, :grade_override
    remove_column :sites, :grade_drop_gap_days
    remove_column :sites, :grade_a_days
    remove_column :sites, :grade_b_days
  end
end
