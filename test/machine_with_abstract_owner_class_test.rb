# frozen_string_literal: true

require_relative 'test_helper'

# A machine declared on an abstract class is inherited by its concrete
# subclasses with the abstract class as its owner. The abstract class has no
# table, so the machine must read the schema from the record's own class when
# loading records of a subclass.
class MachineWithAbstractOwnerClassTest < BaseTestCase
  def setup
    table_name = "abstract_owners_#{SecureRandom.hex(6)}"
    ActiveRecord::Base.connection.create_table(table_name, force: true) { |t| t.string(:state) }

    @abstract = Class.new(ActiveRecord::Base) do
      self.abstract_class = true

      def self.name
        'AbstractOwner'
      end

      state_machine initial: :parked do
        event(:ignite) { transition parked: :idling }
      end
    end

    @model = Class.new(@abstract) do
      self.table_name = table_name

      def self.name
        'AbstractOwnerSubclass'
      end
    end
  end

  def test_should_keep_the_abstract_class_as_the_machine_owner
    assert_same @abstract, @model.state_machine.owner_class
  end

  def test_should_load_a_record_of_a_concrete_subclass
    id = @model.create!.id

    assert_equal 'parked', @model.find(id).state
  end

  def test_should_fire_events_on_a_loaded_record
    record = @model.find(@model.create!.id)

    assert record.ignite
    assert_equal 'idling', @model.find(record.id).state
  end
end

# With direct_assignment: :deny, the writer guard is installed on the abstract
# owner, so concrete subclasses never generate their own attribute writer. The
# guarded writer must still write the attribute, and still refuse direct
# state changes.
class MachineWithAbstractOwnerClassDenyingDirectAssignmentTest < BaseTestCase
  def setup
    table_name = "abstract_deny_owners_#{SecureRandom.hex(6)}"
    ActiveRecord::Base.connection.create_table(table_name, force: true) { |t| t.string(:state) }

    @abstract = Class.new(ActiveRecord::Base) do
      self.abstract_class = true

      def self.name
        'AbstractDenyOwner'
      end

      state_machine initial: :parked, direct_assignment: :deny do
        event(:ignite) { transition parked: :idling }
      end
    end

    @model = Class.new(@abstract) do
      self.table_name = table_name

      def self.name
        'AbstractDenyOwnerSubclass'
      end
    end
  end

  def test_should_create_a_record_in_the_initial_state
    assert_equal 'parked', @model.find(@model.create!.id).state
  end

  def test_should_fire_events_on_a_loaded_record
    record = @model.find(@model.create!.id)

    assert record.ignite
    assert_equal 'idling', @model.find(record.id).state
  end

  def test_should_allow_assigning_the_current_state
    record = @model.create!
    record.state = 'parked'

    assert_equal 'parked', record.state
  end

  def test_should_refuse_a_direct_state_change
    record = @model.create!

    assert_raises(StateMachines::DirectStateAssignment) { record.state = 'idling' }
    assert_equal 'parked', record.state
  end

  def test_should_refuse_a_non_initial_state_on_build
    assert_raises(StateMachines::DirectStateAssignment) { @model.new(state: 'idling') }
  end

  def test_should_refuse_a_direct_state_change_through_an_alias_declared_on_the_subclass
    @model.alias_attribute :status, :state
    record = @model.create!

    assert_raises(StateMachines::DirectStateAssignment) { record.status = 'idling' }
    assert_equal 'parked', record.state
  end

  # Rails 8.2 generates aliases declared on an abstract class in each of its
  # models.
  def test_should_refuse_a_direct_state_change_through_an_alias_declared_on_the_abstract_owner
    @abstract.alias_attribute :status, :state
    record = @model.create!

    assert_raises(StateMachines::DirectStateAssignment) { record.status = 'idling' }
    assert_equal 'parked', record.state
  end
end
