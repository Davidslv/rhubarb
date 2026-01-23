# frozen_string_literal: true

module Rhubarb
  module Canvas
    # Stamping provides header propagation for canvas workflows.
    # Stamps are key-value pairs that flow through task chains and groups,
    # allowing metadata to be passed along with task executions.
    #
    # @example Setting stamps on a signature
    #   sig = add.s(2, 2).stamp(correlation_id: "abc-123", tenant_id: "tenant-1")
    #
    # @example Stamps propagate through chains
    #   chain = add.s(2, 2) | multiply.s(10)
    #   chain.stamp(request_id: "req-123")  # All tasks receive the stamp
    #
    # @example Custom stamp visitor
    #   class TenantStampVisitor < Rhubarb::Canvas::StampVisitor
    #     def visit(signature, stamps)
    #       stamps[:tenant_id] = current_tenant_id
    #     end
    #   end
    #
    module Stamping
      # Default stamps that are always propagated.
      DEFAULT_STAMPS = [
        :correlation_id,
        :parent_id,
        :root_id,
        :group_id,
        :chord_id,
        :trace_id,
        :span_id,
      ].freeze

      # Headers that should not be propagated.
      EXCLUDED_HEADERS = [
        :task_id,
        :id,
        :eta,
        :countdown,
        :expires,
        :retries,
      ].freeze

      # Extend a signature with stamping capabilities.
      module SignatureStamping
        # Add stamps to this signature.
        #
        # @param stamps [Hash] stamps to add
        # @return [self] for chaining
        def stamp(**stamps)
          @stamps ||= {}
          @stamps.merge!(stamps)
          self
        end

        # Get the stamps for this signature.
        #
        # @return [Hash] a copy of the stamps
        def stamps
          @stamps ||= {}
          @stamps.dup
        end

        # Clear all stamps.
        #
        # @return [self]
        def clear_stamps
          @stamps = {}
          self
        end

        # Check if a stamp exists.
        #
        # @param key [Symbol] the stamp key
        # @return [Boolean]
        def stamp?(key)
          stamps.key?(key)
        end

        # Get a specific stamp value.
        #
        # @param key [Symbol] the stamp key
        # @return [Object, nil]
        def get_stamp(key)
          stamps[key]
        end
      end

      # Extend canvas primitives with stamping.
      module CanvasStamping
        # Add stamps to all tasks in this canvas.
        #
        # @param stamps [Hash] stamps to add
        # @return [self] for chaining
        def stamp(**stamps)
          case self
          when Chain
            tasks.each { |t| t.stamp(**stamps) }
          when Group
            tasks.each { |t| t.stamp(**stamps) }
          when Chord
            header.stamp(**stamps)
            body.stamp(**stamps)
          end
          self
        end

        # Get stamps from the first task.
        #
        # @return [Hash]
        def stamps
          case self
          when Chain
            tasks.first&.stamps || {}
          when Group
            tasks.first&.stamps || {}
          when Chord
            body.stamps
          else
            {}
          end
        end
      end

      # Base class for stamp visitors.
      # Visitors can modify stamps as they flow through the workflow.
      class StampVisitor
        # Visit a signature and potentially modify its stamps.
        #
        # @param signature [Signature] the signature being processed
        # @param stamps [Hash] current stamps (mutable)
        # @return [void]
        def visit(signature, stamps)
          # Override in subclass
        end

        # Called before visiting a chain.
        #
        # @param chain [Chain] the chain
        # @param stamps [Hash] current stamps
        def before_chain(chain, stamps)
          # Override in subclass
        end

        # Called after visiting a chain.
        #
        # @param chain [Chain] the chain
        # @param stamps [Hash] current stamps
        def after_chain(chain, stamps)
          # Override in subclass
        end

        # Called before visiting a group.
        #
        # @param group [Group] the group
        # @param stamps [Hash] current stamps
        def before_group(group, stamps)
          # Override in subclass
        end

        # Called after visiting a group.
        #
        # @param group [Group] the group
        # @param stamps [Hash] current stamps
        def after_group(group, stamps)
          # Override in subclass
        end

        # Called before visiting a chord.
        #
        # @param chord [Chord] the chord
        # @param stamps [Hash] current stamps
        def before_chord(chord, stamps)
          # Override in subclass
        end

        # Called after visiting a chord.
        #
        # @param chord [Chord] the chord
        # @param stamps [Hash] current stamps
        def after_chord(chord, stamps)
          # Override in subclass
        end
      end

      # Correlation ID visitor - ensures correlation IDs propagate.
      class CorrelationVisitor < StampVisitor
        def visit(signature, stamps)
          # Ensure correlation_id exists
          stamps[:correlation_id] ||= signature.id
        end
      end

      # Trace context visitor for distributed tracing.
      class TraceContextVisitor < StampVisitor
        def visit(_signature, stamps)
          # Propagate trace context if present in current request
          current = Thread.current[:rhubarb_current_task]
          return unless current

          stamps[:trace_id] ||= current.trace_id if current.respond_to?(:trace_id)
          stamps[:parent_span_id] = current.span_id if current.respond_to?(:span_id)
        end
      end

      # Manager for stamp visitors.
      class StampManager
        attr_reader :visitors

        def initialize
          @visitors = []
        end

        # Add a visitor.
        #
        # @param visitor [StampVisitor] the visitor to add
        # @return [self]
        def add_visitor(visitor)
          @visitors << visitor
          self
        end

        # Remove a visitor.
        #
        # @param visitor [StampVisitor] the visitor to remove
        # @return [self]
        def remove_visitor(visitor)
          @visitors.delete(visitor)
          self
        end

        # Apply all visitors to a signature.
        #
        # @param signature [Signature] the signature
        # @param initial_stamps [Hash] initial stamps
        # @return [Hash] final stamps
        def apply(signature, initial_stamps = {})
          stamps = initial_stamps.dup

          @visitors.each do |visitor|
            visitor.visit(signature, stamps)
          end

          stamps
        end

        # Process a canvas (chain/group/chord) with visitors.
        #
        # @param canvas [Chain, Group, Chord] the canvas
        # @param initial_stamps [Hash] initial stamps
        # @return [void]
        def process(canvas, initial_stamps = {})
          stamps = initial_stamps.dup

          case canvas
          when Chain
            process_chain(canvas, stamps)
          when Group
            process_group(canvas, stamps)
          when Chord
            process_chord(canvas, stamps)
          when Signature
            final_stamps = apply(canvas, stamps)
            canvas.stamp(**final_stamps)
          end
        end

        private

        def process_chain(chain, stamps)
          @visitors.each { |v| v.before_chain(chain, stamps) }

          chain.tasks.each do |task|
            process(task, stamps)
          end

          @visitors.each { |v| v.after_chain(chain, stamps) }
        end

        def process_group(group, stamps)
          @visitors.each { |v| v.before_group(group, stamps) }

          group.tasks.each do |task|
            # Each group task gets a copy of stamps
            process(task, stamps.dup)
          end

          @visitors.each { |v| v.after_group(group, stamps) }
        end

        def process_chord(chord, stamps)
          @visitors.each { |v| v.before_chord(chord, stamps) }

          process_group(chord.header, stamps)
          process(chord.body, stamps)

          @visitors.each { |v| v.after_chord(chord, stamps) }
        end
      end

      # Propagate headers from parent task to child tasks.
      #
      # @param parent_headers [Hash] headers from the parent task
      # @param child [Signature, Chain, Group, Chord] the child canvas
      # @param exclude [Array<Symbol>] headers to exclude
      # @return [void]
      def self.propagate_headers(parent_headers, child, exclude: EXCLUDED_HEADERS)
        return unless parent_headers.is_a?(Hash)

        propagated = parent_headers.reject { |k, _| exclude.include?(k.to_sym) }
        return if propagated.empty?

        case child
        when Signature
          child.stamp(**propagated.transform_keys(&:to_sym))
        when Chain, Group, Chord
          child.stamp(**propagated.transform_keys(&:to_sym))
        end
      end

      # Extract stamps from a request context.
      #
      # @param context [Task::Context] the task context
      # @return [Hash] extracted stamps
      def self.extract_stamps(context)
        stamps = {}

        DEFAULT_STAMPS.each do |key|
          value = context.respond_to?(key) ? context.send(key) : nil
          stamps[key] = value if value
        end

        # Include any custom headers
        if context.respond_to?(:headers) && context.headers.is_a?(Hash)
          context.headers.each do |k, v|
            key = k.to_sym
            stamps[key] = v unless EXCLUDED_HEADERS.include?(key)
          end
        end

        stamps
      end

      # Merge stamps with task options.
      #
      # @param options [Hash] task options
      # @param stamps [Hash] stamps to merge
      # @return [Hash] merged options with stamps in headers
      def self.merge_stamps(options, stamps)
        return options if stamps.empty?

        options = options.dup
        options[:headers] ||= {}
        options[:headers] = options[:headers].merge(stamps.transform_keys(&:to_s))
        options
      end
    end
  end
end

# Extend Signature with stamping
Rhubarb::Canvas::Signature.include(Rhubarb::Canvas::Stamping::SignatureStamping)

# Extend canvas primitives with stamping
Rhubarb::Canvas::Chain.include(Rhubarb::Canvas::Stamping::CanvasStamping)
Rhubarb::Canvas::Group.include(Rhubarb::Canvas::Stamping::CanvasStamping)
Rhubarb::Canvas::Chord.include(Rhubarb::Canvas::Stamping::CanvasStamping)
