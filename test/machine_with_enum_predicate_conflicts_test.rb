# frozen_string_literal: true

require_relative 'test_helper'
require 'stringio'

class MachineWithEnumPredicateConflictsTest < BaseTestCase
  def setup
    @original_stderr = $stderr
    $stderr = StringIO.new

    @model = new_model do
      connection.add_column table_name, :status, :integer, default: 0
      enum :status, { pending: 0, processing: 1 }
    end
  end

  def teardown
    $stderr = @original_stderr
    super
  end

  def test_should_not_warn_about_enum_predicates
    @model.state_machine(:status) { state :pending, :processing }

    assert_no_match(/is already defined/, $stderr.string)
  end

  def test_should_warn_about_predicate_conflicting_with_non_enum_method
    @model.class_eval do
      def archived?
        false
      end
    end
    @model.state_machine(:status) { state :pending, :archived }

    assert_match(/^Instance method "archived\?" is already defined in .+, use generic helper instead/, $stderr.string)
    assert_no_match(/"pending\?"/, $stderr.string)
  end

  def test_should_warn_about_model_predicate_beside_prefixed_enum
    model = new_model do
      connection.add_column table_name, :status, :integer, default: 0
      enum :status, { pending: 0, processing: 1 }, prefix: true
    end
    model.class_eval { define_method(:pending?) { false } }
    model.state_machine(:status) { state :pending, :processing }

    assert_match(/^Instance method "pending\?" is already defined in .+, use generic helper instead/, $stderr.string)
  end

  def test_should_warn_about_another_enums_predicate_beside_prefixed_enum
    model = new_model do
      connection.add_column table_name, :status, :integer, default: 0
      connection.add_column table_name, :review, :integer, default: 0
      enum :status, { pending: 0, processing: 1 }, prefix: true
      enum :review, { pending: 0, approved: 1 }
    end
    model.state_machine(:status) { state :pending, :processing }

    assert_match(/^Instance method "pending\?" is already defined in .+, use generic helper instead/, $stderr.string)
  end

  def test_should_not_warn_beside_prefixed_enum_sharing_a_label
    assert_silent_beside_enum_sharing_a_label(prefix: true)
  end

  def test_should_not_warn_beside_suffixed_enum_sharing_a_label
    assert_silent_beside_enum_sharing_a_label(suffix: true)
  end

  def test_should_warn_about_conflicting_predicate_without_enum
    model = new_model
    model.class_eval do
      def parked?
        false
      end
    end
    model.state_machine { state :parked }

    assert_match(/^Instance method "parked\?" is already defined in .+, use generic helper instead/, $stderr.string)
  end

  def test_should_keep_enum_and_prefixed_predicates
    @model.state_machine(:status) { state :pending, :processing }
    record = @model.create!(status: :pending)

    assert record.pending?
    assert_not record.processing?
    assert record.status_pending?
    assert_not record.status_processing?
  end

  private

  def assert_silent_beside_enum_sharing_a_label(**options)
    @model.class_eval do
      connection.add_column table_name, :review, :integer, default: 0
      reset_column_information
      enum :review, { pending: 0, approved: 1 }, **options
    end
    @model.state_machine(:status) { state :pending, :processing }

    assert_no_match(/is already defined/, $stderr.string)
  end
end
