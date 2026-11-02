class RotationGroupPost < ApplicationRecord
  include ScopedThroughParent
  scoped_through :rotation_group

  belongs_to :rotation_group
  belongs_to :post
end
