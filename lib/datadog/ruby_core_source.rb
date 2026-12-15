require 'datadog/ruby_core_source/version'
require 'rbconfig'

module Datadog
  module RubyCoreSource
    REVISION_MAP = {
        # Add pre-release version here since they do not have patchlevel to refer to.
        # Revision can be found at `revision.h` of ruby sources.
        # Format of this hash:
        # <RUBY_REVISION> => '<sources directory name>', e.g. `61243 => 'ruby-2.5.0-rc1'`
    }

    def self.create_makefile_with_core(hdrs, name)
      # First, see if the gem already has the needed headers
      if hdrs.call
        create_makefile(name)
        return true
      end

      ruby_dir = if stable_ruby?
        "ruby-#{RUBY_VERSION}-p#{RUBY_PATCHLEVEL}"
      else
        extract_beta_ruby_version
      end

      # Check if core headers were already downloaded; if so, use them
      if RbConfig::CONFIG["rubyhdrdir"]
        dest_dir = RbConfig::CONFIG["rubyhdrdir"] + "/" + ruby_dir
        with_cppflags("-I" + dest_dir) {
          if hdrs.call
            create_makefile(name)
            return true
          end
        }
      end

      # Look for sources that ship with gem
      dest_dir = ENV["DATADOG_RUBY_HEADERS_OVERRIDE"] || deduce_packaged_source_dir(ruby_dir)
      no_source_abort(ruby_dir) unless dest_dir && File.directory?(dest_dir)
      $stderr.puts "Using datadog-ruby_core_source headers from #{dest_dir}"

      with_cppflags("-I" + dest_dir) {
        if hdrs.call
          create_makefile(name)
          return true
        end
      }
      return false
    end

    def self.stable_ruby?
      RUBY_PATCHLEVEL >= 0
    end

    def self.deduce_packaged_source_dir(ruby_dir, relative_to: File.dirname(__FILE__))
      prefix = relative_to + '/ruby_core_source/'
      expected_directory = prefix + ruby_dir
      if (RUBY_REVISION.is_a? String or RUBY_REVISION > 0) and File.directory?(expected_directory)
        # We have the exact headers for the current Ruby version
        expected_directory
      elsif stable_ruby?
        # Fallback to an older stable version (e.g. use 4.0.0 headers for 4.0.1)
        ruby_version = Gem::Version.new(RUBY_VERSION)
        major_minor = ruby_version.segments.first(2)
        path, = Dir.glob(prefix + 'ruby-*').
          select { |d| File.directory?(d) }.
          map { |d| [d, ruby_source_dir_version(d)] }.
          reject { |(_, v)| v.prerelease? }.
          select { |(_, v)| v.segments.first(2) == major_minor }.
          sort { |(_, v1), (_, v2)| -(v1 <=> v2) }.
          find { |(_, v)| v <= ruby_version }

        return unless path

        version = File.basename(path)
        fallback_source_warning(ruby_dir, version)
        path
      else
        # We're on a preview/rc/master build, and there's no headers for it
        nil
      end
    end

    def self.ruby_source_dir_version(dir)
      match = /ruby-([0-9\.]+)-((p|rc|preview)[0-9]+)\z/.match(dir)

      # Strip the `pN` suffix if it's a stable version; this ensures that it's treated correctly by the version sorting,
      # otherwise for instance `4.0.0.preview2` > `4.0.0.p0` as far as `Gem::Version is concerned`
      if match[2].match?(/p[0-9]+/)
        Gem::Version.new("#{match[1]}")
      else
        Gem::Version.new("#{match[1]}.#{match[2]}")
      end
    end

    def self.fallback_source_warning(ruby_version, fallback_version)
      warn <<-STR
**************************************************************************
No source for #{ruby_version} (revision #{RUBY_REVISION}) provided with
datadog-ruby_core_source gem. Falling back to #{fallback_version}.
**************************************************************************
STR
    end

    def self.no_source_abort(ruby_version)
      abort <<-STR
Makefile creation failed
**************************************************************************
No source for #{ruby_version} provided with datadog-ruby_core_source gem.
**************************************************************************
STR
    end

    def self.extract_beta_ruby_version
      # Example Ruby description:
      # ruby 3.4.0preview2 (2024-10-07 master 32c733f57b) +PRISM [x86_64-linux]
      beta_suffix = RUBY_DESCRIPTION.split[1].sub(RUBY_VERSION, "")

      if beta_suffix.start_with?("preview", "rc")
        "ruby-#{RUBY_VERSION}-#{beta_suffix}"
      else # Don't touch it
        "ruby-#{RUBY_VERSION}"
      end
    end
  end
end
