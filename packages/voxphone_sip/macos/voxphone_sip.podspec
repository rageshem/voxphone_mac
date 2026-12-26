# VOXPHONE macOS plugin: the shared C++ SIP engine on top of PJSIP (built by tools/build_pjsip_macos.sh).
# Flutter reaches this file through a symlink (macos/Flutter/ephemeral/.symlinks): resolve it to find the project root.
pjsip = ENV['VOX_PJSIP_DIR'] || File.expand_path('../../../build/pjsip_mac', File.realpath(__dir__))
# The engine is built for the Mac that builds the app: the other architecture is excluded from the link.
skip_arch = `uname -m`.strip == 'arm64' ? 'x86_64' : 'arm64'
libs = Dir.glob(File.join(pjsip, 'lib', 'lib*.a')).map { |f| File.basename(f, '.a').sub(/^lib/, '') }.sort

Pod::Spec.new do |s|
  s.name             = 'voxphone_sip'
  s.version          = '1.0.0'
  s.summary          = 'VOXPHONE SIP engine (PJSIP) for macOS.'
  s.description      = 'Wraps PJSIP (pjsua2) behind the Flutter method channel voxphone/sip.'
  s.homepage         = 'https://example.invalid'
  s.license          = { :type => 'Proprietary' }
  s.author           = { 'VOXPHONE' => 'noreply@example.invalid' }
  s.source           = { :path => '.' }
  s.source_files     = 'Classes/**/*.{h,m,mm,cpp}'
  s.dependency 'FlutterMacOS'
  s.platform         = :osx, '11.0'
  s.frameworks       = 'AppKit', 'CoreAudio', 'AudioToolbox', 'AudioUnit', 'CoreServices', 'Security', 'Network', 'Foundation'
  s.libraries        = 'c++'
  s.pod_target_xcconfig = {
    'DEFINES_MODULE' => 'YES',
    'CLANG_CXX_LANGUAGE_STANDARD' => 'c++17',
    'GCC_PREPROCESSOR_DEFINITIONS' => '$(inherited) PJ_AUTOCONF=1',
    'HEADER_SEARCH_PATHS' => "$(inherited) \"#{pjsip}/include\"",
    'LIBRARY_SEARCH_PATHS' => "$(inherited) \"#{pjsip}/lib\"",
    'OTHER_LDFLAGS' => '$(inherited) ' + libs.map { |l| "-l#{l}" }.join(' '),
    'EXCLUDED_ARCHS' => skip_arch
  }
  s.user_target_xcconfig = {
    'LIBRARY_SEARCH_PATHS' => "$(inherited) \"#{pjsip}/lib\"",
    'OTHER_LDFLAGS' => '$(inherited) ' + libs.map { |l| "-l#{l}" }.join(' ') + ' -lc++',
    'EXCLUDED_ARCHS' => skip_arch
  }
end
