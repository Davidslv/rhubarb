# frozen_string_literal: true

require "json"
require "base64"

module Rhubarb
  module Utils
    # Serialization utilities for encoding/decoding task messages and results.
    # Supports multiple formats: JSON (default), MessagePack, and Marshal.
    module Serialization
      SERIALIZERS = {
        json: :JsonSerializer,
        msgpack: :MsgpackSerializer,
        marshal: :MarshalSerializer,
      }.freeze

      DEFAULT_SERIALIZER = :json

      class << self
        def encode(data, serializer: DEFAULT_SERIALIZER)
          get_serializer(serializer).encode(data)
        end

        def decode(payload, serializer: DEFAULT_SERIALIZER)
          get_serializer(serializer).decode(payload)
        end

        def get_serializer(name)
          name = name.to_sym
          raise SerializationError, "Unknown serializer: #{name}" unless SERIALIZERS.key?(name)

          const_get(SERIALIZERS[name])
        end

        def available_serializers
          SERIALIZERS.keys
        end
      end

      # JSON serializer using Ruby's built-in JSON library
      module JsonSerializer
        class << self
          def encode(data)
            JSON.generate(serialize_value(data))
          end

          def decode(payload)
            return nil if payload.nil? || payload.empty?

            deserialize_value(JSON.parse(payload))
          end

          private

          def serialize_value(value)
            case value
            when Hash
              value.transform_keys(&:to_s).transform_values { |v| serialize_value(v) }
            when Array
              value.map { |v| serialize_value(v) }
            when Symbol
              { "__symbol__" => value.to_s }
            when Time
              { "__time__" => value.iso8601(6) }
            when Date
              { "__date__" => value.iso8601 }
            when Exception
              serialize_exception(value)
            else
              value
            end
          end

          def deserialize_value(value)
            case value
            when Hash
              if value.key?("__symbol__")
                value["__symbol__"].to_sym
              elsif value.key?("__time__")
                Time.iso8601(value["__time__"])
              elsif value.key?("__date__")
                Date.iso8601(value["__date__"])
              elsif value.key?("__exception__")
                deserialize_exception(value)
              else
                value.transform_values { |v| deserialize_value(v) }
              end
            when Array
              value.map { |v| deserialize_value(v) }
            else
              value
            end
          end

          def serialize_exception(exc)
            {
              "__exception__" => true,
              "type" => exc.class.name,
              "message" => exc.message,
              "backtrace" => exc.backtrace&.first(20),
            }
          end

          def deserialize_exception(data)
            klass = begin
              Object.const_get(data["type"])
            rescue NameError
              StandardError
            end

            exc = klass.new(data["message"])
            exc.set_backtrace(data["backtrace"]) if data["backtrace"]
            exc
          end
        end
      end

      # MessagePack serializer (requires msgpack gem)
      module MsgpackSerializer
        class << self
          def encode(data)
            require "msgpack"
            MessagePack.pack(data)
          end

          def decode(payload)
            require "msgpack"
            return nil if payload.nil? || payload.empty?

            MessagePack.unpack(payload)
          end
        end
      end

      # Ruby Marshal serializer (Ruby-only, not compatible with other languages)
      module MarshalSerializer
        class << self
          def encode(data)
            Base64.strict_encode64(Marshal.dump(data))
          end

          def decode(payload)
            return nil if payload.nil? || payload.empty?

            Marshal.load(Base64.strict_decode64(payload))
          end
        end
      end
    end
  end
end
