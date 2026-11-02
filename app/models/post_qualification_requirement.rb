# ポストに「この資格を持つ人が何名必要か」。自動配置ではこの人数を満たす
# よう有資格者を優先して入れ、足りなければ画面で警告する。
class PostQualificationRequirement < ApplicationRecord
  include ScopedThroughParent
  scoped_through :post

  belongs_to :post
  belongs_to :qualification

  validates :required_count, numericality: { only_integer: true, greater_than: 0 }
  validates :qualification_id, uniqueness: { scope: :post_id, message: "が重複しています" }
end
