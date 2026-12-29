# A pod that's part of the project, with Swift and Objective-C that use each other.
Pod::Spec.new do |s|
  s.name             = 'Toolbox'
  s.version          = '1.0'
  s.summary          = 'Small things to test with'
  s.source           = { :path => '.' }
  s.ios.deployment_target = '15.0'
  s.swift_version    = '5.0'
  s.source_files     = 'Sources/**/*.{h,m,swift}', 'Private/*.h'
  s.private_header_files = 'Private/*.h'
  s.resource_bundles = { 'Toolbox' => ['Files/*'] }
  s.pod_target_xcconfig = { 'GCC_PREPROCESSOR_DEFINITIONS' => '$(inherited) TOOLBOX_ANSWER=42' }
  s.default_subspecs = 'Old'

  # Code from before iOS managed memory automatically.
  s.subspec 'Old' do |old|
    old.source_files = 'Old/*.{h,m}'
    old.requires_arc = false
  end
end
