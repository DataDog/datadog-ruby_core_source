require 'spec_helper'
require 'datadog/ruby_core_source'
require 'fileutils'
require 'tmpdir'

RSpec.describe Datadog::RubyCoreSource do
  describe '.deduce_packaged_source_dir' do
    before do
      stub_const('RUBY_VERSION', ruby_version)
    end

    context 'when a stable exact match exists' do
      let(:ruby_version) { '3.4.0' }
      let(:ruby_dir) { 'ruby-3.4.0-p0' }

      it 'returns the exact match directory' do
        result = described_class.deduce_packaged_source_dir(ruby_dir)
        expect(result).to end_with("/#{ruby_dir}")
        expect(File.directory?(result)).to be true
      end
    end

    context 'when a preview exact match exists' do
      let(:ruby_version) { '4.0.0' } # Important: "preview" label doesn't show up on RUBY_VERSION
      let(:ruby_dir) { 'ruby-4.0.0-preview2' }

      # We no longer ship preview headers for Ruby 4 but let's pretend they're still around so we can test the code in
      # a more realistic manner
      before do
        @temp_dir_with_preview = Dir.mktmpdir('ruby-core-source-spec-')
        FileUtils.cp_r(File.expand_path('../../lib/datadog/ruby_core_source', __dir__), @temp_dir_with_preview)
        FileUtils.cp_r("#{@temp_dir_with_preview}/ruby_core_source/ruby-4.0.0-p0", "#{@temp_dir_with_preview}/ruby_core_source/ruby-4.0.0-preview2")
      end

      after do
        FileUtils.remove_entry(@temp_dir_with_preview)
      end

      it 'returns the exact match directory' do
        result = described_class.deduce_packaged_source_dir(ruby_dir, relative_to: @temp_dir_with_preview)
        expect(result).to end_with('/ruby-4.0.0-preview2')
        expect(File.directory?(result)).to be true
      end
    end

    shared_context 'with packaged header directories' do
      let(:ruby_version) { '4.1.0' }
      let(:patchlevel) { -1 }
      let(:ruby_dir) { described_class.extract_beta_ruby_version }

      before do
        stub_const('RUBY_PATCHLEVEL', patchlevel)
        stub_const('RUBY_DESCRIPTION', "ruby #{ruby_version}#{version_suffix} [x86_64-linux]")
        @temp_dir = Dir.mktmpdir('ruby-core-source-spec-')
        header_dirs.each { |dir| FileUtils.mkdir_p("#{@temp_dir}/ruby_core_source/#{dir}") }
      end

      after do
        FileUtils.remove_entry(@temp_dir)
      end
    end

    describe 'support for using dev-rubyX.Y.Z-202XMMDD headers' do
      include_context 'with packaged header directories'
      let(:header_dirs) { %w[ruby-4.1.0-preview2 dev-4.1.0-20261214] }

      context 'when current ruby is a dev build' do
        let(:version_suffix) { 'dev' }

        it 'returns the snapshot directory and emits a fallback warning' do
          expect(described_class).to receive(:fallback_source_warning).with(ruby_dir, 'dev-4.1.0-20261214')

          result = described_class.deduce_packaged_source_dir(ruby_dir, relative_to: @temp_dir)
          expect(result).to end_with('/dev-4.1.0-20261214')
          expect(File.directory?(result)).to be true
        end
      end

      context 'when current ruby is a stable release' do
        let(:version_suffix) { '' }
        let(:patchlevel) { 0 }
        let(:ruby_dir) { 'ruby-4.1.0-p0' }

        it 'falls back to the same-version snapshot before preview headers' do
          expect(described_class).to receive(:fallback_source_warning).with(ruby_dir, 'dev-4.1.0-20261214')

          result = described_class.deduce_packaged_source_dir(ruby_dir, relative_to: @temp_dir)
          expect(result).to end_with('/dev-4.1.0-20261214')
          expect(File.directory?(result)).to be true
        end

        context 'when the exact stable headers exist' do
          let(:header_dirs) { super() + [ruby_dir] }

          it 'returns the exact match without a fallback warning' do
            expect(described_class).not_to receive(:fallback_source_warning)

            result = described_class.deduce_packaged_source_dir(ruby_dir, relative_to: @temp_dir)
            expect(result).to end_with("/#{ruby_dir}")
            expect(File.directory?(result)).to be true
          end
        end
      end

      context 'when a preview exact match exists' do
        let(:version_suffix) { 'preview2' }

        it 'returns the exact match directory' do
          result = described_class.deduce_packaged_source_dir(ruby_dir, relative_to: @temp_dir)
          expect(result).to end_with('/ruby-4.1.0-preview2')
          expect(File.directory?(result)).to be true
        end
      end

      context 'when a release candidate exact match is missing' do
        let(:version_suffix) { 'rc1' }

        it 'falls back to the preview headers' do
          expect(described_class).to receive(:fallback_source_warning).with(ruby_dir, 'ruby-4.1.0-preview2')

          result = described_class.deduce_packaged_source_dir(ruby_dir, relative_to: @temp_dir)
          expect(result).to end_with('/ruby-4.1.0-preview2')
          expect(File.directory?(result)).to be true
        end
      end
    end

    context 'when exact match does not exist' do
      context 'when a snapshot for the running dev version does not exist' do
        include_context 'with packaged header directories'
        let(:version_suffix) { 'dev' }
        let(:header_dirs) { %w[ruby-4.1.0-preview2 ruby-4.1.0-preview3 dev-4.2.0-20261215] }

        it 'falls back to the latest preview' do
          expect(described_class).to receive(:fallback_source_warning).with(ruby_dir, 'ruby-4.1.0-preview3')

          result = described_class.deduce_packaged_source_dir(ruby_dir, relative_to: @temp_dir)
          expect(result).to end_with('/ruby-4.1.0-preview3')
          expect(File.directory?(result)).to be true
        end
      end

      context 'with a patch version upgrade and there are no preview headers' do
        let(:ruby_version) { '3.4.1' }
        let(:ruby_dir) { 'ruby-3.4.1-p0' }

        it 'falls back to the closest older version' do
          expect(described_class).to receive(:fallback_source_warning).with(ruby_dir, 'ruby-3.4.0-p0')

          result = described_class.deduce_packaged_source_dir(ruby_dir)
          expect(result).to end_with('/ruby-3.4.0-p0')
          expect(File.directory?(result)).to be true
        end
      end

      context 'with a patch version upgrade and there are preview headers' do
        let(:ruby_version) { '4.0.1' }
        let(:ruby_dir) { 'ruby-4.0.1-p0' }

        it 'falls back to the closest older version' do
          expect(described_class).to receive(:fallback_source_warning).with(ruby_dir, 'ruby-4.0.0-p0')

          result = described_class.deduce_packaged_source_dir(ruby_dir)
          expect(result).to end_with('/ruby-4.0.0-p0')
          expect(File.directory?(result)).to be true
        end
      end

      context 'with a preview version' do
        let(:ruby_version) { '4.0.0' } # Important: "preview" label doesn't show up on RUBY_VERSION
        let(:ruby_dir) { 'ruby-4.0.0-preview3' }

        it 'falls back to the stable version' do
          expect(described_class).to receive(:fallback_source_warning).with(ruby_dir, 'ruby-4.0.0-p0')

          result = described_class.deduce_packaged_source_dir(ruby_dir)
          expect(result).to end_with('/ruby-4.0.0-p0')
          expect(File.directory?(result)).to be true
        end
      end
    end
  end

  describe '.ruby_source_dir_version' do
     it 'parses stable versions correctly' do
       expect(described_class.ruby_source_dir_version('ruby-2.7.0-p0')).to eq(Gem::Version.new('2.7.0'))
       expect(described_class.ruby_source_dir_version('ruby-3.4.1-p0')).to eq(Gem::Version.new('3.4.1'))
     end

     it 'parses preview/rc versions correctly' do
       expect(described_class.ruby_source_dir_version('ruby-3.4.0-preview1')).to eq(Gem::Version.new('3.4.0.preview1'))
       expect(described_class.ruby_source_dir_version('ruby-4.0.0-rc2')).to eq(Gem::Version.new('4.0.0.rc2'))
     end
  end
end
