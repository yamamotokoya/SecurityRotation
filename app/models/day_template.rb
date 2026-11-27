# 以前の「ひな形」(その日に必要な配置場所の組み合わせに名前を付けて保存したもの)。
# 2026-11-26 に画面から外した(「基本の配置場所」で足りるようになったため)。データ(day_templates・day_template_posts)は
# 残しているので、モデルは、現場(Site)・配置場所(Post)を消すときに一緒に消すため(外部キー)と、
# 以前のサンプルデータを消すため(SampleData.clear!)だけに使う。新しくは作らない。
class DayTemplate < ApplicationRecord
  include SiteScoped
  has_many :day_template_posts, dependent: :destroy
  has_many :posts, through: :day_template_posts
end
