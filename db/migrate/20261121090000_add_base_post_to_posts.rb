# 基本の配置場所(ROADMAP 2-14。PostActivation の先頭)。
# - posts.base_post: 基本の配置場所の印。その日の「必要」をまだ決めていない日は、この印の配置場所を「必要」として扱う。
#   今ある配置場所には付けない(今の使い方を勝手に変えない)
# - work_days.posts_decided: その日の「必要」を決めた印(必要が1つも無い日に、「まだ決めていない日」と
#   「全部外した日」を見分けるため)。今日より前の日はもう済んだ日なので、今ある日は決めた日にしておく
#   (あとで基本の配置場所を決めても、過去の日の「必要」が増えないように)
class AddBasePostToPosts < ActiveRecord::Migration[8.1]
  def up
    add_column :posts, :base_post, :boolean, default: false, null: false
    add_column :work_days, :posts_decided, :boolean, default: false, null: false

    execute <<~SQL
      UPDATE work_days SET posts_decided = #{quoted_true} WHERE date < #{quote(Date.current)}
    SQL
  end

  def down
    remove_column :work_days, :posts_decided
    remove_column :posts, :base_post
  end
end
