Pod::Spec.new do |s|
  s.name             = 'Agent44'
  s.version          = '0.7.0' # keep in step with Agent44Core.podspec
  s.summary          = 'agent44 for iOS: in-app support chat, your help center with AI answers, in-app messages, force updates, What\'s New and push.'
  s.description      = <<-DESC
    Add customer support to your iOS app in a few minutes: a chat with your team and AI agent,
    a help center, "update your app" screens and What's New, managed from your agent44 dashboard.
  DESC
  s.homepage         = 'https://agent44.ai/platforms/ios'
  s.license          = { :type => 'MIT', :file => 'LICENSE' }
  s.author           = { 'agent44' => 'support@agent44.ai' }
  s.source           = { :git => 'https://github.com/agent44-ai/agent44-ios.git', :tag => "v#{s.version}" }
  s.ios.deployment_target = '15.0'
  s.swift_versions   = ['5.9', '5.10']
  s.source_files     = 'Sources/Agent44/**/*.swift'
  s.resource_bundles = {
    'Agent44Privacy' => ['Sources/Agent44/PrivacyInfo.xcprivacy'],
    'Agent44Assets' => ['Sources/Agent44/Images/*.png'],
  }
  s.frameworks       = 'SwiftUI', 'UIKit', 'WebKit', 'PhotosUI', 'UserNotifications'
  s.dependency 'Agent44Core', s.version.to_s
  s.pod_target_xcconfig = { 'OTHER_SWIFT_FLAGS' => '-package-name agent44' }
end
