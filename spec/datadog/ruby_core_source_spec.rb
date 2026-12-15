require 'spec_helper'
require 'datadog/ruby_core_source'
require 'fileutils'
require 'mkmf'
require 'tmpdir'

RSpec.describe Datadog::RubyCoreSource do
  describe '.create_makefile_with_core' do
    subject(:result) { described_class.create_makefile_with_core(header_check, 'test_extension') }

    before do
      allow(described_class).to receive(:deduce_packaged_source_dir).and_return(packaged_source_dir)
    end

    context 'when matching headers exist' do
      let(:packaged_source_dir) { __dir__ }

      context 'when the header check passes' do
        let(:header_check) { proc { $CPPFLAGS == "-I#{packaged_source_dir}" } }

        it 'creates the Makefile and returns true' do
          expect(described_class).to receive(:create_makefile).with('test_extension')
          expect(result).to be(true)
        end
      end

      context 'when the header check fails' do
        let(:header_check) { proc { false } }

        it do
          expect(result).to be(false)
        end
      end
    end

    context 'when matching headers do not exist' do
      let(:packaged_source_dir) { nil }
      let(:header_check) { proc { false } }

      it do
        expect(result).to eq(:no_matching_headers)
      end
    end

    context 'on Ruby 3.4.0, which was released with RUBY_PATCHLEVEL -1' do
      let(:packaged_source_dir) { nil }
      let(:header_check) { proc { false } }

      before do
        stub_const('RUBY_VERSION', '3.4.0')
        stub_const('RUBY_PATCHLEVEL', -1)
        stub_const('RUBY_REVISION', 'f45010833071b953744658842369e3496dfacb48')
        stub_const('RUBY_DESCRIPTION', 'ruby 3.4.0dev (2024-12-25 master f450108330) +PRISM [x86_64-linux]')
      end

      it 'uses the ruby-3.4.0-p0 headers' do
        result
        expect(described_class).to have_received(:deduce_packaged_source_dir).with('ruby-3.4.0-p0')
      end
    end
  end

  describe '.deduce_packaged_source_dir' do
    let(:stable_ruby_patchlevel) { 0 }
    let(:unstable_ruby_patchlevel) { -1 }

    around do |example|
      Dir.mktmpdir('ruby-core-source-spec-') do |dir|
        @temp_dir = dir
        example.run
      end
    end

    before do
      stub_const('RUBY_VERSION', ruby_version)
      stub_const('RUBY_PATCHLEVEL', patchlevel)
    end

    context 'when a stable exact match exists' do
      let(:patchlevel) { stable_ruby_patchlevel }
      let(:ruby_version) { '3.4.0' }
      let(:ruby_dir) { 'ruby-3.4.0-p0' }

      it 'returns the exact match directory' do
        result = described_class.deduce_packaged_source_dir(ruby_dir)
        expect(result).to end_with("/#{ruby_dir}")
        expect(File.directory?(result)).to be true
      end
    end

    context 'when an unstable (preview/rc) exact match exists' do
      let(:patchlevel) { unstable_ruby_patchlevel }
      let(:ruby_version) { '4.0.0' } # Important: "preview" label doesn't show up on RUBY_VERSION
      let(:ruby_dir) { 'ruby-4.0.0-preview2' }

      # We no longer ship preview headers for Ruby 4 but let's pretend they're still around so we can test the code in
      # a more realistic manner
      before do
        FileUtils.cp_r(File.expand_path('../../lib/datadog/ruby_core_source', __dir__), @temp_dir)
        FileUtils.cp_r("#{@temp_dir}/ruby_core_source/ruby-4.0.0-p0", "#{@temp_dir}/ruby_core_source/ruby-4.0.0-preview2")
      end

      it 'returns the exact match directory' do
        result = described_class.deduce_packaged_source_dir(ruby_dir, relative_to: @temp_dir)
        expect(result).to end_with('/ruby-4.0.0-preview2')
        expect(File.directory?(result)).to be true
      end
    end

    context 'when exact match does not exist' do
      context 'with a stable ruby' do
        let(:patchlevel) { stable_ruby_patchlevel }
        let(:ruby_version) { '3.4.1' }
        let(:ruby_dir) { 'ruby-3.4.1-p0' }

        it 'falls back to the closest older version' do
          expect(described_class).to receive(:fallback_source_warning).with(ruby_dir, 'ruby-3.4.0-p0')

          result = described_class.deduce_packaged_source_dir(ruby_dir)
          expect(result).to end_with('/ruby-3.4.0-p0')
          expect(File.directory?(result)).to be true
        end

        context 'when no headers exist for the same minor version' do
          let(:ruby_version) { '3.6.0' }
          let(:ruby_dir) { 'ruby-3.6.0-p0' }

          it 'does not try to use newer or older headers' do
            expect(described_class.deduce_packaged_source_dir(ruby_dir)).to be_nil
          end
        end
      end

      context 'with a stable version and newer preview/rc headers' do
        let(:patchlevel) { stable_ruby_patchlevel }
        let(:ruby_version) { '4.1.1' }
        let(:ruby_dir) { 'ruby-4.1.1-p0' }

        it 'falls back to the closest older stable version' do
          %w[ruby-4.1.0-p0 ruby-4.1.1-preview2 ruby-4.1.1-rc1].each do |dir|
            FileUtils.mkdir_p("#{@temp_dir}/ruby_core_source/#{dir}")
          end
          expect(described_class).to receive(:fallback_source_warning).with(ruby_dir, 'ruby-4.1.0-p0')

          result = described_class.deduce_packaged_source_dir(ruby_dir, relative_to: @temp_dir)
          expect(result).to end_with('/ruby-4.1.0-p0')
          expect(File.directory?(result)).to be true
        end

        it 'never picks unstable headers' do
          FileUtils.mkdir_p("#{@temp_dir}/ruby_core_source/ruby-4.1.1-preview2")
          expect(described_class.deduce_packaged_source_dir(ruby_dir, relative_to: @temp_dir)).to be_nil
        end
      end

      context 'with an unstable version' do
        let(:patchlevel) { unstable_ruby_patchlevel }
        let(:ruby_version) { '4.0.0' }

        %w[ruby-4.0.0-preview3 ruby-4.0.0-rc1 ruby-4.0.0].each do |ruby_dir|
          it "never picks non-exact headers for #{ruby_dir}, including stable ones" do
            expect(described_class).not_to receive(:fallback_source_warning)
            expect(described_class.deduce_packaged_source_dir(ruby_dir)).to be_nil
          end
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
