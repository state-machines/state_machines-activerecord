# frozen_string_literal: true

require_relative 'test_helper'

class MachineWithValidationsAndCustomAttributeTest < BaseTestCase
  def setup
    @model = new_model
    @machine = StateMachines::Machine.new(@model, :status, attribute: :state)
    @machine.state :parked

    @record = @model.new
  end

  def test_should_add_validation_errors_to_custom_attribute
    @record = create_in_state(@model, 'invalid')

    assert_not @record.valid?
    assert_equal ['State is invalid'], @record.errors.full_messages

    @record.update_column(:state, 'parked')
    assert @record.valid?
  end
end
