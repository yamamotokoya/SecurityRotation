class DayTemplatePost < ApplicationRecord
  include ScopedThroughParent
  scoped_through :day_template

  belongs_to :day_template
  belongs_to :post

  validates :post_id, uniqueness: { scope: :day_template_id }
end
