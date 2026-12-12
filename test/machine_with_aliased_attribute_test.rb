# frozen_string_literal: true

require_relative 'test_helper'

class MachineWithAliasedAttributeTest < BaseTestCase
  def setup
    @model = new_model do
      alias_attribute :vehicle_status, :state
    end

    @machine = StateMachines::Machine.new(@model, :status, attribute: :vehicle_status)
    @machine.state :parked

    @record = @model.new
  end

  def test_should_check_custom_attribute_for_predicate
    @record.vehicle_status = nil
    assert_not @record.status?(:parked)

    assert create_in_state(@model, 'parked', column: :vehicle_status).status?(:parked)
  end
end
