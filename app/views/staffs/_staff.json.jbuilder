json.extract! staff, :id, :employee_number, :name, :staff_type, :branch_name, :notes, :created_at, :updated_at
json.url staff_url(staff, format: :json)
