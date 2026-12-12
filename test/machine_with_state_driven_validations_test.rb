# frozen_string_literal: true

require_relative 'test_helper'

class MachineWithStateDrivenValidationsTest < BaseTestCase
  def setup
    @model = new_model do
      attr_accessor :seatbelt
    end

    @machine = StateMachines::Machine.new(@model)
    @machine.state :first_gear, :second_gear do
      validates :seatbelt, presence: true
    end
    @machine.other_states :parked
  end

  def test_should_be_valid_if_validation_fails_outside_state_scope
    record = create_in_state(@model, 'parked')
    record.seatbelt = nil
    assert record.valid?
  end

  def test_should_be_invalid_if_validation_fails_within_state_scope
    record = create_in_state(@model, 'first_gear')
    record.seatbelt = nil
    assert_not record.valid?
  end

  def test_should_be_valid_if_validation_succeeds_within_state_scope
    record = create_in_state(@model, 'second_gear')
    record.seatbelt = true
    assert record.valid?
  end
end
