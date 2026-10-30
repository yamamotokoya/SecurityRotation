class DayTemplatePost < ApplicationRecord
  belongs_to :day_template
  belongs_to :post

  validates :post_id, uniqueness: { scope: :day_template_id }
end
