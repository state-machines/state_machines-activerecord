# frozen_string_literal: true

require 'state_machines-activemodel'
require 'active_record'
require 'state_machines/integrations/active_record/version'
require 'state_machines/integrations/active_record/type/integer'
require 'state_machines/integrations/active_record/state_guard'
require 'state_machines/integrations/active_record/force_state'

module StateMachines
  module Integrations # :nodoc:
    # Adds support for integrating state machines with ActiveRecord models.
    #
    # == Examples
    #
    # Below is an example of a simple state machine defined within an
    # ActiveRecord model:
    #
    #   class Vehicle < ApplicationRecord
    #     state_machine :initial => :parked do
    #       event :ignite do
    #         transition :parked => :idling
    #       end
    #     end
    #   end
    #
    # The examples in the sections below will use the above class as a
    # reference.
    #
    # == Actions
    #
    # By default, the action that will be invoked when a state is transitioned
    # is the +save+ action.  This will cause the record to save the changes
    # made to the state machine's attribute.  *Note* that if any other changes
    # were made to the record prior to transition, then those changes will
    # be saved as well.
    #
    # For example,
    #
    #   vehicle = Vehicle.create          # => #<Vehicle id: 1, name: nil, state: "parked">
    #   vehicle.name = 'Ford Explorer'
    #   vehicle.ignite                    # => true
    #   vehicle.reload                    # => #<Vehicle id: 1, name: "Ford Explorer", state: "idling">
    #
    # *Note* that if you want a transition to update additional attributes of the record,
    # either the changes need to be made in a +before_transition+ callback or you need
    # to save the record manually.
    #
    # == Events
    #
    # As described in StateMachines::InstanceMethods#state_machine, event
    # attributes are created for every machine that allow transitions to be
    # performed automatically when the object's action (in this case, :save)
    # is called.
    #
    # In ActiveRecord, these automated events are run in the following order:
    # * before validation - Run before callbacks and persist new states, then validate
    # * before save - If validation was skipped, run before callbacks and persist new states, then save
    # * after save - Run after callbacks
    #
    # For example,
    #
    #   vehicle = Vehicle.create          # => #<Vehicle id: 1, name: nil, state: "parked">
    #   vehicle.state_event               # => nil
    #   vehicle.state_event = 'invalid'
    #   vehicle.valid?                    # => false
    #   vehicle.errors.full_messages      # => ["State event is invalid"]
    #
    #   vehicle.state_event = 'ignite'
    #   vehicle.valid?                    # => true
    #   vehicle.save                      # => true
    #   vehicle.state                     # => "idling"
    #   vehicle.state_event               # => nil
    #
    # Note that this can also be done on a mass-assignment basis:
    #
    #   vehicle = Vehicle.create(:state_event => 'ignite')  # => #<Vehicle id: 1, name: nil, state: "idling">
    #   vehicle.state                                       # => "idling"
    #
    # This technique is always used for transitioning states when the +save+
    # action (which is the default) is configured for the machine.
    #
    # === Security implications
    #
    # Beware that public event attributes mean that events can be fired
    # whenever mass-assignment is being used. If you want to prevent malicious
    # users from tampering with events through URLs / forms, you should use
    # Rails' strong parameters to control which attributes are permitted:
    #
    #   class VehiclesController < ApplicationController
    #     def vehicle_params
    #       params.require(:vehicle).permit(:color, :make, :model)
    #       # Exclude state_event to prevent tampering
    #     end
    #   end
    #
    # If you want to only have *some* events be able to fire via mass-assignment,
    # you can build two state machines (one public and one protected) like so:
    #
    #   class Vehicle < ApplicationRecord
    #     # Define private machine
    #     state_machine do
    #       # Define private events here
    #     end
    #
    #     # Public machine targets the same state as the private machine
    #     state_machine :public_state, :attribute => :state do
    #       # Define public events here
    #     end
    #
    #     # Control access via strong parameters in your controller
    #   end
    #
    # == Direct state assignment
    #
    # By default the machine's attribute can be written directly. Declare
    # <tt>direct_assignment: :deny</tt> to make state changes through the
    # model event-only:
    #
    #   class Vehicle < ActiveRecord::Base
    #     state_machine initial: :parked, direct_assignment: :deny do
    #       event(:ignite) { transition parked: :idling }
    #     end
    #   end
    #
    # The default for machines that do not set the option is
    # <tt>StateMachines::Integrations::ActiveRecord.direct_assignment</tt>
    # (+:allow+); set it to +:deny+ to opt every machine in.
    #
    # With +:deny+, state changes through the model are event-only. Writing a different
    # state directly (the attribute writer, mass assignment, an alias,
    # <tt>record[:state] =</tt>, +write_attribute+, building a record with a
    # non-initial state, or a callback doing any of these) raises
    # StateMachines::DirectStateAssignment before the value changes, and
    # +save+ refuses to persist a state changed behind the writer's back.
    # Assigning the state the record already holds is allowed and runs
    # nothing.
    #
    #   vehicle = Vehicle.create      # => #<Vehicle id: 1, name: nil, state: "parked">
    #   vehicle.state = 'idling'      # => StateMachines::DirectStateAssignment
    #   vehicle.ignite                # => true
    #
    # Raw persistence (+update_column+, +update_columns+, +update_all+,
    # +insert_all+ / +upsert_all+, SQL) stays outside the machine for data
    # repair: no event is inferred and no callback runs. Reload live
    # instances afterwards. See StateGuard for the details.
    #
    # == Transactions
    #
    # In order to ensure that any changes made during transition callbacks
    # are rolled back during a failed attempt, every transition is wrapped
    # within a transaction.
    #
    # For example,
    #
    #   class Message < ApplicationRecord
    #   end
    #
    #   Vehicle.state_machine do
    #     before_transition do |vehicle, transition|
    #       Message.create(:content => transition.inspect)
    #       false
    #     end
    #   end
    #
    #   vehicle = Vehicle.create      # => #<Vehicle id: 1, name: nil, state: "parked">
    #   vehicle.ignite                # => false
    #   Message.count                 # => 0
    #
    # *Note* that only before callbacks that halt the callback chain and
    # failed attempts to save the record will result in the transaction being
    # rolled back.  If an after callback halts the chain, the previous result
    # still applies and the transaction is *not* rolled back.
    #
    # To turn off transactions:
    #
    #   class Vehicle < ApplicationRecord
    #     state_machine :initial => :parked, :use_transactions => false do
    #       ...
    #     end
    #   end
    #
    # == Validations
    #
    # As mentioned in StateMachines::Machine#state, you can define behaviors,
    # like validations, that only execute for certain states. One *important*
    # caveat here is that, due to a constraint in ActiveRecord's validation
    # framework, custom validators will not work as expected when defined to run
    # in multiple states.  For example:
    #
    #   class Vehicle < ApplicationRecord
    #     state_machine do
    #       ...
    #       state :first_gear, :second_gear do
    #         validate :speed_is_legal
    #       end
    #     end
    #   end
    #
    # In this case, the <tt>:speed_is_legal</tt> validation will only get run
    # for the <tt>:second_gear</tt> state.  To avoid this, you can define your
    # custom validation like so:
    #
    #   class Vehicle < ApplicationRecord
    #     state_machine do
    #       ...
    #       state :first_gear, :second_gear do
    #         validate {|vehicle| vehicle.speed_is_legal}
    #       end
    #     end
    #   end
    #
    # == Validation errors
    #
    # If an event fails to successfully fire because there are no matching
    # transitions for the current record, a validation error is added to the
    # record's state attribute to help in determining why it failed and for
    # reporting via the UI.
    #
    # For example,
    #
    #   vehicle = Vehicle.create                      # => #<Vehicle id: 1, name: nil, state: "parked">
    #   vehicle.ignite                                # => true
    #   vehicle.ignite                                # => false
    #   vehicle.errors.full_messages                  # => ["State cannot transition via \"ignite\""]
    #
    # If an event fails to fire because of a validation error on the record and
    # *not* because a matching transition was not available, no error messages
    # will be added to the state attribute.
    #
    # In addition, if you're using the <tt>ignite!</tt> version of the event,
    # then the failure reason (such as the current validation errors) will be
    # included in the exception that gets raised when the event fails.  For
    # example, assuming there's a validation on a field called +name+ on the class:
    #
    #   vehicle = Vehicle.new
    #   vehicle.ignite!       # => StateMachines::InvalidTransition: Cannot transition state via :ignite from :parked
    #                              # (Reason(s): Name cannot be blank)
    #
    # == Scopes
    #
    # To assist in filtering models with specific states, a series of scopes
    # are defined on the model for finding records with or without a
    # particular set of states.
    #
    # These scopes are essentially the functional equivalent of the
    # following definitions:
    #
    #   class Vehicle < ApplicationRecord
    #     # with_states also aliased to with_state
    #     scope :with_states, ->(states) { states.present? ? where(state: states) : all }
    #
    #     # without_states also aliased to without_state
    #     scope :without_states, ->(states) { states.present? ? where.not(state: states) : all }
    #   end
    #
    # *Note*, however, that the states are converted to their stored values
    # before being passed into the query.
    #
    # Because of the way scopes work in ActiveRecord, they can be
    # chained like so:
    #
    #   Vehicle.with_state(:parked).order(id: :desc)
    #
    # Note that states can also be referenced by the string version of their
    # name:
    #
    #   Vehicle.with_state('parked')
    #
    # === Transparent Scopes
    #
    # When `nil` is passed to any of the state scopes, they return `all` records
    # without applying any filters. This allows for more flexible scope chaining
    # in search interfaces:
    #
    #   Vehicle.with_state(params[:state])  # Returns all vehicles if params[:state] is nil
    #   Vehicle.where(color: 'red').with_state(nil)  # Returns all red vehicles
    #
    # == Callbacks
    #
    # All before/after transition callbacks defined for ActiveRecord models
    # behave in the same way that other ActiveRecord callbacks behave.  The
    # object involved in the transition is passed in as an argument.
    #
    # For example,
    #
    #   class Vehicle < ApplicationRecord
    #     state_machine :initial => :parked do
    #       before_transition any => :idling do |vehicle|
    #         vehicle.put_on_seatbelt
    #       end
    #
    #       before_transition do |vehicle, transition|
    #         # log message
    #       end
    #
    #       event :ignite do
    #         transition :parked => :idling
    #       end
    #     end
    #
    #     def put_on_seatbelt
    #       ...
    #     end
    #   end
    #
    # Note, also, that the transition can be accessed by simply defining
    # additional arguments in the callback block.
    #
    # === Failure callbacks
    #
    # +after_failure+ callbacks allow you to execute behaviors when a transition
    # is allowed, but fails to save.  This could be useful for something like
    # auditing transition attempts.  Since callbacks run within transactions in
    # ActiveRecord, a save failure will cause any records that get created in
    # your callback to roll back.  You can work around this issue like so:
    #
    #   class TransitionLog < ApplicationRecord
    #     connects_to database: { writing: :primary, reading: :primary }
    #   end
    #
    #   class Vehicle < ApplicationRecord
    #     state_machine do
    #       after_failure do |vehicle, transition|
    #         TransitionLog.create(:vehicle => vehicle, :transition => transition)
    #       end
    #
    #       ...
    #     end
    #   end
    #
    # The +TransitionLog+ model establishes a separate connection to the database
    # that allows new records to be saved without being affected by rollbacks
    # in the +Vehicle+ model's transaction.
    #
    # === Callback Order
    #
    # Callbacks occur in the following order.  Callbacks specific to state_machine
    # are bolded.  The remaining callbacks are part of ActiveRecord.
    #
    # * (-) save
    # * (-) begin transaction (if enabled)
    # * (1) *before_transition*
    # * (-) valid
    # * (2) before_validation
    # * (-) validate
    # * (3) after_validation
    # * (4) before_save
    # * (5) before_create
    # * (-) create
    # * (6) after_create
    # * (7) after_save
    # * (8) *after_transition*
    # * (-) end transaction (if enabled)
    # * (9) after_commit
    # * (10) *after_transition* callbacks defined with <tt>:after_commit => true</tt>
    #
    # An +after_transition+ callback defined with the <tt>:after_commit</tt>
    # option is deferred until the surrounding database transaction has been
    # committed (and discarded if it rolls back).  See the documentation for
    # +after_transition+ in this integration for more details.
    #
    # == Internationalization
    #
    # Any error message that is generated from performing invalid
    # transitions can be localized.  The following default translations are used:
    #
    #   en:
    #     activerecord:
    #       errors:
    #         messages:
    #           invalid: "is invalid"
    #           # %{value} = attribute value, %{state} = Human state name
    #           invalid_event: "cannot transition when %{state}"
    #           # %{value} = attribute value, %{event} = Human event name, %{state} = Human current state name
    #           invalid_transition: "cannot transition via %{event}"
    #
    # You can override these for a specific model like so:
    #
    #   en:
    #     activerecord:
    #       errors:
    #         models:
    #           user:
    #             invalid: "is not valid"
    #
    # In addition to the above, you can also provide translations for the
    # various states / events in each state machine.  Using the Vehicle example,
    # state translations will be looked for using the following keys, where
    # +model_name+ = "vehicle", +machine_name+ = "state" and +state_name+ = "parked":
    # * <tt>activerecord.state_machines.#{model_name}.#{machine_name}.states.#{state_name}</tt>
    # * <tt>activerecord.state_machines.#{model_name}.states.#{state_name}</tt>
    # * <tt>activerecord.state_machines.#{machine_name}.states.#{state_name}</tt>
    # * <tt>activerecord.state_machines.states.#{state_name}</tt>
    #
    # Event translations will be looked for using the following keys, where
    # +model_name+ = "vehicle", +machine_name+ = "state" and +event_name+ = "ignite":
    # * <tt>activerecord.state_machines.#{model_name}.#{machine_name}.events.#{event_name}</tt>
    # * <tt>activerecord.state_machines.#{model_name}.events.#{event_name}</tt>
    # * <tt>activerecord.state_machines.#{machine_name}.events.#{event_name}</tt>
    # * <tt>activerecord.state_machines.events.#{event_name}</tt>
    #
    # An example translation configuration might look like so:
    #
    #   es:
    #     activerecord:
    #       state_machines:
    #         states:
    #           parked: 'estacionado'
    #         events:
    #           park: 'estacionarse'
    module ActiveRecord
      include Base
      include ActiveModel

      # The default options to use for state machines using this integration
      @defaults = { action: :save, use_transactions: true }
      @auto_convert_integer_state_attributes = true
      @direct_assignment = :allow

      # Values accepted by the +direct_assignment+ machine option
      DIRECT_ASSIGNMENT_MODES = %i[allow deny].freeze

      # Forgets the refusal reasons recorded on a record when it is reloaded:
      # they describe attempts made against the state being discarded.
      module RefusalReset
        # Reloads the record and forgets its refusal reasons.
        #
        # @return [ActiveRecord::Base] the reloaded record
        # @see StateMachines::Event#refusal
        def reload(*)
          super.tap { StateMachines::Event.clear_refusals(self) }
        end
      end

      # Machine-specific methods for enum integration
      module MachineMethods
        # Enum integration metadata storage
        attr_accessor :enum_integration

        # Hook called after machine initialization
        def after_initialize
          super
          initialize_enum_integration

          register_integer_type if register_integer_type?
        end

        # Hook called when a machine is assigned to a class, including when an
        # inherited machine is cloned for an STI subclass. The cloned machine
        # carries the parent's @integer_type_registered flag while the subclass
        # still inherits the parent's attribute type, which references the
        # parent machine's state collection. Re-register so the subclass type
        # sees this machine's (cloned) states, picking up subclass-added states
        # as they are defined.
        #
        # Also makes reload forget the record's refusal reasons (see
        # {RefusalReset}) and installs the guard making state changes
        # event-only (see {StateGuard}).
        #
        # @param klass [Class] the new owner class
        # @return [Class] the assigned owner class
        def owner_class=(klass)
          super.tap do
            klass.include(RefusalReset) unless klass < RefusalReset
            klass.include(ForceState) unless klass < ForceState
            StateGuard.install(klass, attribute) if direct_assignment_denied?
            register_integer_type if integer_type_registered?
          end
        end

        # How direct writes of the machine's attribute are treated: +:allow+
        # (they go through untouched) or +:deny+ (state changes are
        # event-only, see {StateGuard}). Set per machine with the
        # +direct_assignment+ option, defaulting to
        # {ActiveRecord.direct_assignment}.
        #
        # @return [Symbol] +:allow+ or +:deny+
        # @raise [ArgumentError] when the configured value is not a known mode
        def direct_assignment
          @direct_assignment ||= begin
            mode = integration_options.fetch(:direct_assignment) { ActiveRecord.direct_assignment }
            unless DIRECT_ASSIGNMENT_MODES.include?(mode)
              raise ArgumentError,
                    "Invalid direct_assignment: #{mode.inspect} (expected one of #{DIRECT_ASSIGNMENT_MODES.inspect})"
            end

            mode
          end
        end

        # @return [Boolean] whether state changes through the model are
        #   event-only
        def direct_assignment_denied?
          direct_assignment == :deny
        end

        # Check if enum integration should be enabled for this machine
        def detect_enum_integration
          return nil unless owner_class.defined_enums.key?(attribute.to_s)

          {
            enabled: true,
            prefix: true,
            suffix: false,
            scopes: true,
            enum_values: owner_class.defined_enums[attribute.to_s] || {},
            original_enum_methods: detect_existing_enum_methods,
            state_machine_methods: []
          }
        end

        # The machine's +enum+ option, which sets +prefix+, +suffix+ and +scopes+
        #
        # @raise [ArgumentError] when it is not a Hash, carries any other key,
        #   or is given for an attribute that is not a Rails enum
        def enum_options
          return {} unless integration_options.key?(:enum)

          options = integration_options[:enum]
          unless options.is_a?(Hash)
            raise ArgumentError, "Invalid enum: #{options.inspect} (expected a Hash of :prefix, :suffix and :scopes)"
          end

          options.assert_valid_keys(:prefix, :suffix, :scopes)
          return options if owner_class.defined_enums.key?(attribute.to_s)

          raise ArgumentError, "The enum option needs a Rails enum on #{attribute.inspect}, declared before the machine"
        end

        # Initialize enum integration if enum is detected
        def initialize_enum_integration
          options = enum_options
          detected_config = detect_enum_integration
          return unless detected_config

          # Store enum integration metadata
          self.enum_integration = detected_config.merge(options)
        end

        # Override state method to trigger method generation after states are defined
        def state(*, &)
          result = super

          # Generate methods after each state addition if enum integration is enabled
          generate_state_machine_methods if enum_integrated?

          # States defined after initialization (e.g. adding an explicit value
          # to the initial state) can change how the column default maps to
          # states, so re-evaluate the conflicting-default warning
          recheck_conflicting_attribute_default if integer_type_registered?

          result
        end

        # Sets the initial state, remembering whether one was configured
        # explicitly. Without an explicit initial state the attribute's schema
        # default may supply it (see {#initial_state}).
        #
        # @param new_initial_state [Symbol, Proc, nil] the initial state name,
        #   a lambda resolving it per record, or nil for none
        # @return [Symbol, Proc, nil] the assigned initial state
        def initial_state=(new_initial_state)
          @explicit_initial_state = !new_initial_state.nil?
          super
        end

        # Gets the initial state for the given record.
        #
        # An explicit +initial:+ (static or dynamic) always wins. Without one,
        # the attribute's schema default (the database column default, or a
        # default declared through the Attributes API) is used when it names a
        # defined state. The default is read lazily, when a record is built, so
        # defining the machine never requires the table to exist. A default
        # that names no defined state is ignored and the initial state stays
        # nil (the class-load conflicting-default warning reports it).
        #
        # @param object [ActiveRecord::Base] the record being initialized
        # @return [StateMachines::State, nil] the initial state
        def initial_state(object)
          return super if explicit_initial_state?

          schema_default_state || super
        end

        # Whether the machine's attribute is not backed by a database column
        # (aliases resolve to their target). Reads the class's memoized
        # columns, so it is cheap enough to call for every loaded record.
        # Returns false while the schema cannot be read.
        #
        # @param klass [Class] the model class whose schema is read; pass the
        #   record's class, since a machine inherited from an abstract class
        #   keeps that table-less class as its owner
        # @return [Boolean]
        def transient_attribute?(klass = owner_class)
          name = attribute.to_s
          !klass.columns_hash.key?(klass.attribute_aliases.fetch(name, name))
        rescue ::ActiveRecord::StatementInvalid, ::ActiveRecord::ConnectionNotEstablished
          false
        end

        # Whether the machine was given an explicit (non-nil) initial state.
        #
        # @return [Boolean]
        def explicit_initial_state?
          !!@explicit_initial_state
        end

        # Warns at most once when the column default conflicts with the
        # machine's initial state. The conflict is re-evaluated as states are
        # defined, so remember when the warning has been issued. No warning is
        # issued when the machine has no explicit initial state and the column
        # default names a defined state: the default then *is* the initial
        # state.
        def check_conflicting_attribute_default
          return if @attribute_default_conflict_warned || schema_default_initial_state?

          initial_state = states.detect(&:initial)
          conflict = !owner_class_attribute_default.nil? && (
            dynamic_initial_state? || !owner_class_attribute_default_matches?(initial_state)
          )
          return unless conflict

          @attribute_default_conflict_warned = true
          super
        end

        # Returns true when this machine should use the custom integer attribute type
        # to convert between Ruby state names and integer database values. This only
        # applies to non-enum integer columns when automatic conversion is enabled.
        def register_integer_type?
          StateMachines::Integrations::ActiveRecord.auto_convert_integer_state_attributes &&
            integer_column? &&
            !enum_integrated?
        end

        # Check if this machine has enum integration enabled
        def enum_integrated?
          enum_integration && enum_integration[:enabled]
        end

        # Get the enum mapping for this attribute
        def enum_mapping
          return {} unless enum_integrated?

          enum_integration[:enum_values] || {}
        end

        # Get list of original enum methods that were preserved
        def original_enum_methods
          return [] unless enum_integrated?

          enum_integration[:original_enum_methods] || []
        end

        # Get list of state machine methods that were generated
        def state_machine_methods
          return [] unless enum_integrated?

          enum_integration[:state_machine_methods] || []
        end

        def integer_type_registered?
          !!@integer_type_registered
        end

        # Creates a callback that will be invoked *after* a transition is
        # performed, so long as the given requirements match the transition.
        #
        # In addition to the configuration options supported by the core
        # +after_transition+ (see StateMachines::Machine#after_transition), the
        # ActiveRecord integration supports:
        # * <tt>:after_commit</tt> - Defer execution of the callback until the
        #   database transaction wrapping the transition has been committed.
        #   When no transaction is open at that point, the callback runs
        #   immediately.  When the transaction (or an outer transaction wrapping
        #   it) is rolled back, the callback is discarded.
        #
        # This is the safe place to enqueue background jobs that reference the
        # record (e.g. via GlobalID), since a regular +after_transition+ runs
        # inside the transaction, before the record's changes are visible to
        # other connections:
        #
        #   class Vehicle < ApplicationRecord
        #     state_machine do
        #       after_transition on: :ignite, after_commit: true do |vehicle|
        #         EngineWarmupJob.perform_later(vehicle)
        #       end
        #
        #       ...
        #     end
        #   end
        #
        # Note that a deferred callback cannot halt the callback chain or
        # affect the result of the transition: by the time it runs, the
        # transition has already been committed.  For the same reason, an
        # exception raised by a deferred callback is not propagated (doing so
        # would revert the record's in-memory state even though the database
        # was already updated); it is reported to +ActiveSupport.error_reporter+
        # (+Rails.error+) instead.  Conditions (<tt>:if</tt>/<tt>:unless</tt>)
        # and state requirements are evaluated when the transition is
        # performed, not at commit time.
        #
        # Like ActiveRecord's own +after_commit+, a surrounding
        # <tt>transaction(joinable: false)</tt> wrapper is transparent: the
        # callback fires at the inner commit.  This is what makes it fire
        # under transactional test fixtures.
        def after_transition(*args, **options, &block)
          # The flag may hide in a legacy trailing positional options hash
          positional_options = args.last.is_a?(Hash) ? args.pop.dup : {}
          options = positional_options.merge(options)

          # Only a boolean is the flag — a non-boolean value is the implicit
          # state-requirement form for a state named :after_commit
          flag = options[:after_commit]
          return super unless flag == true || flag == false

          options.delete(:after_commit)
          return super unless flag

          # Method handling goes to a real Callback (reusing core's binding,
          # arity and :do semantics); branch matching stays on the wrapper so
          # conditions are evaluated at transition time
          parsed = parse_callback_arguments(args, options)
          method_options = parsed.slice(:do, :bind_to_object)
          method_options[:terminator] = callback_terminator
          branch_options = parsed.except(:do, :bind_to_object, :terminator)

          deferred = Callback.new(:after, method_options, &block)

          super(**branch_options, bind_to_object: false) do |object, transition|
            object.class.current_transaction.after_commit do
              # The transition's catch(:halt) is gone at commit time
              catch(:halt) { deferred.call(object, {}, transition) }
            rescue StandardError => e
              # Raising would roll back in-memory state already committed; report instead
              ActiveSupport.error_reporter.report(e, handled: false, source: 'state_machines-activerecord')
            end
          end
        end

        # Writes a value to the record. A state write is the machine's own
        # (initialization, a transition persisting its destination, a
        # rollback), so it is authorized for the duration of this single
        # write: callbacks running around it are not (see {StateGuard}).
        #
        # @param object [ActiveRecord::Base] record being written
        # @param attr_sym [Symbol] attribute kind (:state, :event, ...)
        # @param value [Object] the value to write
        # @param ivar [Boolean] whether to write an instance variable
        # @return [Object] the written value
        def write(object, attr_sym, value, ivar = false)
          return super unless attr_sym == :state && !ivar

          StateGuard.authorize(object, StateGuard.guarded_name(self)) { super }
        end

        # Runs state events around validation, first refusing to start a
        # transition from a state changed without an event.
        #
        # @param object [ActiveRecord::Base] record being validated
        def around_validation(object, &)
          StateGuard.verify_before_transitions!(object)
          super
        end

        # Machine internals (state matching, validations) call read() to get the
        # current state value and compare it against state.value. The custom
        # integer type already returns the canonical value when state values are
        # uniform: raw integers when every named state has an explicit integer
        # value (passthrough), name strings when none do (state.value is the
        # name). Only machines mixing explicit and auto-indexed values need an
        # override, because the type returns name strings while the explicit
        # states match on integers; map the stored value back to the matched
        # state's canonical state.value.
        #
        # @param object [ActiveRecord::Base] record being read
        # @param attr_sym [Symbol] attribute kind (:state, :event, ...)
        # @param ivar [Boolean] whether to read from an instance variable
        # @return [Object] a value machine internals can match on state.value
        def read(object, attr_sym, ivar = false)
          return super unless integer_type_registered? && attr_sym == :state
          return super unless mixed_integer_state_values?

          raw = object.read_attribute_before_type_cast(attribute.to_s)
          if raw.is_a?(::String) || raw.is_a?(::Symbol)
            matched = states.detect { |s| s.name && s.name.to_s == raw.to_s }
            return matched.value if matched
          end

          name = owner_class.type_for_attribute(attribute.to_s).deserialize(raw)
          matched = states.detect { |s| s.name && s.name.to_s == name.to_s }
          matched ? matched.value : raw
        end

        protected

        # Claims the conflict between a state's predicate and the predicate
        # the Rails enum on the same attribute defined.  Any other conflict is
        # left to the default, which warns.
        #
        # @param method [String] the predicate that is already defined
        # @return [Boolean] whether the conflict is expected
        def ignore_method_conflict?(method)
          enum_predicate?(method.to_s) || super
        end

        private

        # Whether +method+ is a predicate the enum on this machine's attribute
        # defined, rather than the model or another enum sharing the label.
        #
        # @param method [String] the predicate name
        # @return [Boolean]
        def enum_predicate?(method)
          enum_integrated? && defined_by_enum?(method) && reads_own_enum?(method)
        end

        # Whether Rails' enum code, rather than the model, defined +method+.
        #
        # @param method [String]
        # @return [Boolean]
        def defined_by_enum?(method)
          return false unless owner_class.method_defined?(method)

          owner_class.instance_method(method).source_location&.first&.end_with?('active_record/enum.rb') || false
        end

        # Whether the enum predicate +method+ compares this machine's
        # attribute.  It is called on a blank record whose enum readers record
        # which one it read, so no database is touched.  Anything unexpected
        # answers false, which keeps the conflict warning.
        #
        # @param method [String]
        # @return [Boolean]
        def reads_own_enum?(method)
          read = nil
          probe = owner_class.allocate
          owner_class.defined_enums.each_key do |name|
            probe.define_singleton_method(:"#{name}_for_database") { read = name }
          end
          owner_class.instance_method(method).bind_call(probe)
          read == attribute.to_s
        rescue StandardError
          false
        end

        # Whether the schema default supplies the initial state: there is no
        # explicit initial state and the default names a defined state.
        #
        # @return [Boolean]
        def schema_default_initial_state?
          !explicit_initial_state? && !schema_default_state.nil?
        end

        # Finds the named state matching the attribute's schema default.
        #
        # @return [StateMachines::State, nil] the matching state, or nil when
        #   there is no default (or no readable schema) or it names no state
        def schema_default_state
          return if owner_class_attribute_default.nil?

          states.detect { |state| state.name && owner_class_attribute_default_matches?(state) }
        end

        # Re-runs the conflicting-default check for states defined after
        # initialization. Skipped until an initial state exists (the DSL block
        # evaluates before initial_state= during Machine.new).
        #
        # @return [void]
        def recheck_conflicting_attribute_default
          return unless states.detect(&:initial)

          check_conflicting_attribute_default
        end

        # Returns true when named states mix explicit integer values with
        # auto-indexed (name-valued) states. Uses value(false) so dynamic
        # (Proc) state values are never evaluated for this metadata decision.
        #
        # @return [Boolean]
        def mixed_integer_state_values?
          named = states.select(&:name)
          explicit = named.count { |s| s.value(false).is_a?(::Integer) }
          explicit.positive? && explicit < named.size
        end

        # Returns true when the state machine attribute is backed by an integer column
        def integer_column?
          return false unless owner_class.respond_to?(:type_for_attribute)
          return false unless owner_class.connected? && owner_class.table_exists?

          owner_class.type_for_attribute(attribute.to_s).type == :integer
        rescue ::ActiveRecord::StatementInvalid, ::ActiveRecord::ConnectionNotEstablished
          false
        end

        # Registers a custom AR attribute type so that integer columns transparently
        # convert between state name strings and stored integers.
        # Saves the raw column default first so the conflicting-default check
        # (which fires later, during initial_state=) still compares raw integers.
        def register_integer_type
          @raw_integer_column_default = owner_class.column_defaults[attribute.to_s]
          @integer_type_registered = true

          # When re-registering (e.g. for an STI subclass that inherited the
          # parent's custom type), unwrap it to keep the column's original type
          # as the passthrough delegate.
          current_type = owner_class.type_for_attribute(attribute.to_s)
          raw_type = current_type.is_a?(StateMachines::Type::Integer) ? current_type.raw_type : current_type

          owner_class.attribute(attribute.to_s, StateMachines::Type::Integer.new(states, raw_type: raw_type))
        end

        # Detect existing enum methods for this attribute
        def detect_existing_enum_methods
          return [] unless owner_class.defined_enums.key?(attribute.to_s)

          enum_values = owner_class.defined_enums[attribute.to_s]
          methods = []

          enum_values.each_key do |value|
            # Predicate methods like 'active?'
            predicate = "#{value}?"
            methods << predicate if owner_class.method_defined?(predicate)

            # Bang methods like 'active!'
            bang_method = "#{value}!"
            methods << bang_method if owner_class.method_defined?(bang_method)

            # Scope methods (class-level)
            methods << value.to_s if owner_class.respond_to?(value)
            methods << "not_#{value}" if owner_class.respond_to?("not_#{value}")
          end

          methods
        end

        # Generate method name with prefix/suffix based on configuration
        def generate_state_method_name(state_name, method_type)
          return state_name unless enum_integrated?

          config = enum_integration
          base_name = case method_type
                      when :predicate
                        "#{state_name}?"
                      when :bang
                        "#{state_name}!"
                      else
                        state_name.to_s
                      end

          # Apply prefix
          if config[:prefix]
            prefix = config[:prefix] == true ? "#{attribute}_" : "#{config[:prefix]}_"
            base_name = "#{prefix}#{base_name}"
          end

          # Apply suffix
          if config[:suffix]
            suffix = config[:suffix] == true ? "_#{attribute}" : "_#{config[:suffix]}"
            base_name = base_name.gsub(/(\?|!)$/, "#{suffix}\\1")
            base_name = "#{base_name}#{suffix}" unless base_name.end_with?('?', '!')
          end

          base_name
        end

        # Generate state machine methods with conflict resolution
        def generate_state_machine_methods
          return unless enum_integrated?

          # Initialize tracking if not already done
          @processed_states ||= Set.new
          enum_integration[:state_machine_methods] ||= []

          # Get all states for this machine
          states.each do |state|
            state_name = state.name.to_s
            next if state.nil? # Skip nil state
            next if @processed_states.include?(state_name) # Skip already processed states

            # Generate predicate method (e.g., status_pending?)
            predicate_method = generate_state_method_name(state_name, :predicate)
            if predicate_method != "#{state_name}?"
              define_state_predicate_method(state_name, predicate_method)
              track_generated_method(predicate_method)
            end

            # Generate bang method (e.g., status_pending!)
            bang_method = generate_state_method_name(state_name, :bang)
            if bang_method != "#{state_name}!"
              define_state_bang_method(state_name, bang_method)
              track_generated_method(bang_method)
            end

            # Generate scope methods (e.g., status_pending) if scopes are enabled
            if enum_integration[:scopes]
              scope_method = generate_state_method_name(state_name, :scope)
              if scope_method != state_name
                define_state_scope_method(state_name, scope_method)
                track_generated_method(scope_method)
              end
            end

            # Mark this state as processed
            @processed_states.add(state_name)
          end
        end

        # Define a prefixed predicate method for a state
        def define_state_predicate_method(state_name, method_name)
          machine_attribute = attribute
          target_state_name = state_name.to_sym
          owner_class.define_method(method_name) do
            machine = self.class.state_machine(machine_attribute)
            machine.states.matches?(self, target_state_name)
          end
        end

        # Define a prefixed bang method for a state
        def define_state_bang_method(state_name, method_name)
          owner_class.define_method(method_name) do
            # Raise an error with actionable guidance
            raise "#{method_name} is a conflict-resolution placeholder. " \
                  "Use the original enum method '#{state_name}!' or state machine events instead."
          end
        end

        # Define a prefixed scope method for a state
        def define_state_scope_method(state_name, method_name)
          machine_attribute = attribute
          scope_lambda = lambda do |value = true|
            machine = state_machine(machine_attribute)
            state_value = machine.states[state_name.to_sym].value
            if value
              where(machine_attribute => state_value)
            else
              where.not(machine_attribute => state_value)
            end
          end

          owner_class.define_singleton_method(method_name, &scope_lambda)
          owner_class.define_singleton_method("not_#{method_name}") do
            public_send(method_name, false)
          end
        end

        # Track generated state machine methods for introspection
        def track_generated_method(method_name)
          return unless enum_integrated?

          # Use a Set to ensure no duplicates
          enum_integration[:state_machine_methods] ||= []
          return if enum_integration[:state_machine_methods].include?(method_name)

          enum_integration[:state_machine_methods] << method_name
        end
      end

      # Include MachineMethods to make enum integration methods available on machine instances
      include MachineMethods

      class << self
        attr_accessor :auto_convert_integer_state_attributes

        # Default +direct_assignment+ mode for machines that do not set one:
        # +:allow+ (default) or +:deny+. Read when a machine is defined.
        #
        # @return [Symbol]
        attr_accessor :direct_assignment

        # @return [Array<Symbol>] machine options added by this integration
        def integration_options
          %i[direct_assignment enum]
        end

        # Classes that inherit from ActiveRecord::Base will automatically use
        # the ActiveRecord integration.
        def matching_ancestors
          [::ActiveRecord::Base]
        end

        # Initializes the states of a record loaded from the database for the
        # machines whose attribute is not a database column (an
        # +attr_accessor+ or a column-less Attributes API attribute). Loading
        # skips +initialize+, so without this such records would start with a
        # blank state. Column-backed machines are left alone: the stored value,
        # even NULL, is the record's state. Only blank attributes are filled,
        # static initial states before dynamic ones (which may depend on them),
        # and before +after_find+/+after_initialize+ callbacks run, so those
        # callbacks see the initialized state (and may fire events from it).
        # The writes are the machine's own, so they are authorized (see
        # {StateGuard}) and run no callbacks.
        #
        # @param record [ActiveRecord::Base] the record being loaded
        # @return [void]
        def initialize_transient_states(record)
          machines = record.class.state_machines.values.select { |machine| machine.transient_attribute?(record.class) }
          static, dynamic = machines.partition { |machine| !machine.dynamic_initial_state? }
          (static + dynamic).each { |machine| machine.initialize_state(record) }
        end

        # Initializes the states of a new record. A dynamic initial state is
        # applied even over a column default, like a static one: the column
        # default is already in the attribute, so core's dynamic pass (which
        # only fills a blank attribute) would keep it. A state the caller
        # passed is left in place for {StateGuard} to check. Dynamic states
        # are evaluated after static ones, which they may depend on; the
        # caller's +new+ block runs afterwards, so it cannot be overwritten.
        #
        # @param record [ActiveRecord::Base] the record being built
        # @param attributes [Hash] the attributes given to +new+, aliases
        #   resolved, plus the scope's attributes
        # @return [void]
        def initialize_new_record_states(record, attributes)
          machines = record.class.state_machines
          machines.initialize_states(record, { dynamic: false }, attributes)

          given = attributes.keys.map(&:to_s)
          machines.each_value do |machine|
            next unless machine.dynamic_initial_state?

            machine.initialize_state(record, force: !given.include?(StateGuard.guarded_name(machine)))
          end
        end
      end

      protected

      # Only runs validations on the action if using <tt>:save</tt>
      def runs_validations_on_action?
        action == :save
      end

      # Gets the db default for the machine's attribute, resolving attribute
      # aliases to the underlying column. For integer columns the raw
      # pre-type-registration default is returned so that
      # check_conflicting_attribute_default can compare integers to integers.
      # Returns nil while the schema cannot be read (no connection, no table).
      #
      # @return [Object, nil] the default value
      def owner_class_attribute_default
        return @raw_integer_column_default if defined?(@raw_integer_column_default)
        return unless owner_class.connected? && owner_class.table_exists?

        owner_class.column_defaults[owner_class.attribute_aliases.fetch(attribute.to_s, attribute.to_s)]
      rescue ::ActiveRecord::StatementInvalid, ::ActiveRecord::ConnectionNotEstablished
        nil
      end

      # Checks whether the given state matches the column default. When the
      # custom integer type is registered, auto-indexed states match on their
      # name string while the column default is a raw integer, so the default
      # is also compared through the type's mapping (e.g. 0 matches the first
      # auto-indexed state).
      #
      # @param state [StateMachines::State] the state to compare (the initial state)
      # @return [Boolean] whether the column default represents this state
      def owner_class_attribute_default_matches?(state)
        matches = super
        return matches if matches || !integer_type_registered?

        default = owner_class_attribute_default
        state.matches?(owner_class.type_for_attribute(attribute.to_s).deserialize(default))
      end

      def define_state_initializer
        define_helper :instance, <<-END_EVAL, __FILE__, __LINE__ + 1
          def initialize(attributes = nil, *)
            StateMachines::Integrations::ActiveRecord::StateGuard.begin_construction(self)
            super(attributes) do |*args|
              attributes = (attributes || {}).transform_keys { |key| self.class.attribute_aliases[key.to_s] || key }
              scoped_attributes = attributes.merge(self.class.scope_attributes)

              StateMachines::Integrations::ActiveRecord.initialize_new_record_states(self, scoped_attributes)
              StateMachines::Integrations::ActiveRecord::StateGuard.finish_construction(self)
              yield(*args) if block_given?
            end
          end

          def init_with_attributes(attributes, new_record = false)
            super do |record|
              StateMachines::Integrations::ActiveRecord.initialize_transient_states(record)
              yield record if block_given?
            end
          end
        END_EVAL
      end

      # Uses around callbacks to run state events if using the :save hook
      def define_action_hook
        if action_hook == :save
          define_helper :instance, <<-END_EVAL, __FILE__, __LINE__ + 1
              def save(*, **)
                self.class.state_machine(#{name.inspect}).send(:around_save, self) { super }
              end

              def save!(*, **)
                result = self.class.state_machine(#{name.inspect}).send(:around_save, self) { super }
                result || raise(ActiveRecord::RecordInvalid.new(self))
              end

              def changed_for_autosave?
                super || self.class.state_machines.any? {|name, machine| machine.action == :save && machine.read(self, :event)}
              end
          END_EVAL
        else
          super
        end
      end

      # Runs state events around the machine's :save action
      def around_save(object, &)
        StateGuard.verify_before_transitions!(object)
        object.class.state_machines.transitions(object, action).perform(&)
      end

      # Creates a scope for finding records *with* a particular state or
      # states for the attribute
      def create_with_scope(_name)
        attr_name = attribute
        lambda do |klass, values|
          if values.present?
            klass.where(attr_name => values)
          else
            klass.all
          end
        end
      end

      # Creates a scope for finding records *without* a particular state or
      # states for the attribute
      def create_without_scope(_name)
        attr_name = attribute
        lambda do |klass, values|
          if values.present?
            klass.where.not(attr_name => values)
          else
            klass.all
          end
        end
      end

      # Runs a new database transaction, rolling back any changes by raising
      # an ActiveRecord::Rollback exception if the yielded block fails
      # (i.e. returns false).
      def transaction(object)
        result = nil
        object.class.transaction do
          raise ::ActiveRecord::Rollback unless (result = yield)
        end
        result
      end

      def locale_path
        "#{File.dirname(__FILE__)}/active_record/locale.rb"
      end

      private

      # ActiveModel's use of method_missing / respond_to for attribute methods
      # breaks both ancestor lookups and defined?(super).  Need to special-case
      # the existence of query attribute methods.
      def owner_class_ancestor_has_method?(scope, method)
        scope == :instance && method == "#{attribute}?" ? owner_class : super
      end
    end
    register(ActiveRecord)
  end
end
