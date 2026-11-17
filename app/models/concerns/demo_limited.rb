# 見本(Organization#demo?。DemoSite の先頭)で、1つの見本に作れる数の上限。
#
#   demo_limit 40, "スタッフ", "人"
#
# 今の現場・会社(Current)の見本のときだけ、新しく作る行を数えて止める(本物の会社には何もしない)。
# 数えるのは既定の絞り込み(今の現場・会社)の中。見本は現場が1つなので、その見本の分だけになる
module DemoLimited
  extend ActiveSupport::Concern

  class_methods do
    def demo_limit(limit, label, unit)
      validate(on: :create) do
        next unless Current.organization&.demo?
        next if self.class.count < limit

        errors.add(:base, "見本では#{label}は#{limit}#{unit}までです。申し込むと上限なく登録できます")
      end
    end
  end
end
