Pod::Spec.new do |s|
  s.name             = 'Agent44Core'
  s.version          = '0.7.1' # keep in step with agent44SDKVersion in Sources/Agent44Core/Core/Log.swift
  s.summary          = 'agent44 for iOS, headless: every API (chat, help center, in-app messages, push) and no UI.'
  s.homepage         = 'https://agent44.ai/platforms/ios'
  s.license          = { :type => 'MIT', :file => 'LICENSE' }
  s.author           = { 'agent44' => 'support@agent44.ai' }
  s.source           = { :git => 'https://github.com/agent44-ai/agent44-ios.git', :tag => "v#{s.version}" }
  s.ios.deployment_target = '15.0'
  s.swift_versions   = ['5.9', '5.10']
  s.source_files     = 'Sources/Agent44Core/**/*.swift'
  s.frameworks       = 'Foundation', 'Security'
  # `package` declarations are shared with the Agent44 pod, as in Swift Package Manager.
  s.pod_target_xcconfig = { 'OTHER_SWIFT_FLAGS' => '-package-name agent44' }
end
