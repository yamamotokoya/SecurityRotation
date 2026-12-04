# ポストに「この資格を持つ人が何名必要か」。自動配置ではこの人数を満たす
# よう有資格者を優先して入れ、足りなければ画面で警告する。
class PostQualificationRequirement < ApplicationRecord
  include ScopedThroughParent
  scoped_through :post

  belongs_to :post
  belongs_to :qualification

  # 配置場所の編集の欄に出す資格名(今ある資格から選ぶか、新しい名前を入れる。PostsController で資格に直す)
  attr_writer :qualification_name
  def qualification_name = @qualification_name || qualification&.name

  validates :required_count, numericality: { only_integer: true, greater_than: 0 }
  validates :qualification_id, uniqueness: { scope: :post_id, message: "が重複しています" }
end
