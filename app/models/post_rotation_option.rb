# 1つの配置場所が「日によって違うグループの循環を採用したい」場合に使う、
# 候補となる配置タイプ／循環グループの組み合わせ。
#
# Post自身の rotation_type / rotation_group_code は「現在採用中（本日の
# 時間割生成で実際に使われる）」の1件だけを保持する。このモデルは、
# 将来切り替えて使うための候補一覧を保持し、
# PostsController#select_rotation_option で選んだ候補の内容を
# Post#rotation_type / rotation_group_code へコピーして切り替える。
class PostRotationOption < ApplicationRecord
  include ScopedThroughParent
  scoped_through :post

  belongs_to :post

  validates :rotation_type, inclusion: { in: %w[multi_post single_post fixed], message: "を選んでください" }
  validates :group_code, presence: true, if: -> { rotation_type == "multi_post" }
  validates :post_id, uniqueness: { scope: [ :rotation_type, :group_code ] }

  before_validation { self.group_code = nil unless rotation_type == "multi_post" }

  # 一覧・切り替えセレクトでの表示ラベル
  def label
    case rotation_type
    when "multi_post" then "🔄 #{group_code}"
    when "fixed"       then "📌 固定配置"
    else                    "👤 単独配置"
    end
  end

  # このPostで現在採用中の内容と一致するか
  def currently_selected?
    post.rotation_type == rotation_type && post.rotation_group_code == group_code
  end
end
