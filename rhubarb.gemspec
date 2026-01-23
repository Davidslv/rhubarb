# frozen_string_literal: true

require_relative 'lib/rhubarb/version'

Gem::Specification.new do |spec|
  spec.name = 'rhubarb'
  spec.version = Rhubarb::VERSION
  spec.authors = ['Davidslv']
  spec.email = ['davidslv@users.noreply.github.com']

  spec.summary = 'Distributed task queue for Ruby, compatible with Python Celery'
  spec.description = 'Rhubarb is a Ruby port of Python Celery, providing distributed task queues with support for multiple brokers (RabbitMQ, Redis) and result backends.'
  spec.homepage = 'https://github.com/Davidslv/rhubarb'
  spec.license = 'MIT'
  spec.required_ruby_version = '>= 3.0.0'

  spec.metadata['homepage_uri'] = spec.homepage
  spec.metadata['source_code_uri'] = spec.homepage
  spec.metadata['changelog_uri'] = "#{spec.homepage}/blob/main/CHANGELOG.md"

  spec.files = Dir.chdir(__dir__) do
    `git ls-files -z`.split("\x0").reject do |f|
      (File.expand_path(f) == __FILE__) ||
        f.start_with?(*%w[bin/ test/ spec/ features/ .git .github appveyor Gemfile])
    end
  end
  spec.bindir = 'exe'
  spec.executables = spec.files.grep(%r{\Aexe/}) { |f| File.basename(f) }
  spec.require_paths = ['lib']

  # Core dependencies
  spec.add_dependency 'base64' # Required for Ruby 3.4+
  spec.add_dependency 'bunny', '~> 2.20'
  spec.add_dependency 'concurrent-ruby', '~> 1.2'
  spec.add_dependency 'connection_pool', '>= 2.3', '< 4.0'
  spec.add_dependency 'msgpack', '~> 1.6'
  spec.add_dependency 'redis', '>= 4.0'
  spec.add_dependency 'thor', '~> 1.2'
  spec.add_dependency 'tzinfo', '~> 2.0'

  # Development dependencies
  spec.add_development_dependency 'rake', '~> 13.0'
  spec.add_development_dependency 'rspec', '~> 3.12'
  spec.add_development_dependency 'rubocop', '~> 1.50'
  spec.add_development_dependency 'rubocop-rspec', '~> 2.20'
  spec.add_development_dependency 'simplecov', '~> 0.22'
  spec.add_development_dependency 'yard', '~> 0.9'
end
