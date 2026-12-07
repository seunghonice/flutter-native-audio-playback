Pod::Spec.new do |s|
  s.name             = 'native_audio_playback'
  s.version          = '0.1.0-rc.1'
  s.summary          = 'Native background audio playback with lock screen controls.'
  s.description      = 'Flutter plugin for native background audio playback and lock screen controls on iOS.'
  s.homepage         = 'https://github.com/seunghonice/flutter-native-audio-playback'
  s.license           = { :type => 'MIT', :file => '../LICENSE' }
  s.author           = { 'IWillTech' => 'dev@iwilltech.com' }
  s.source           = { :path => '.' }
  s.source_files     = 'native_audio_playback/Sources/native_audio_playback/**/*.swift'
  s.dependency 'Flutter'
  s.platform         = :ios, '15.0'
  s.swift_version    = '5.9'
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES' }
end
