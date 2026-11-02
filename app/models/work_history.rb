class WorkHistory < ApplicationRecord
  include SiteScoped
  belongs_to :staff
end
