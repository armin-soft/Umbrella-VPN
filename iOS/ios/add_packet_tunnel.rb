require 'xcodeproj'

project_path = File.join(__dir__, 'Runner.xcodeproj')
project = Xcodeproj::Project.open(project_path)
runner = project.targets.find { |t| t.name == 'Runner' }
raise 'Runner target not found' unless runner

unless project.targets.any? { |t| t.name == 'PacketTunnel' }
  extension = project.new_target(
    :app_extension, 'PacketTunnel', :ios, '15.0', project.products_group, :swift
  )
  group = project.main_group.find_subpath('PacketTunnel', true)
  group.set_source_tree('<group>')
  group.set_path('PacketTunnel')
  %w[PacketTunnelProvider.swift ExtensionPlatformInterface.swift Info.plist PacketTunnel.entitlements].each do |name|
    ref = group.new_reference(name)
    extension.add_file_references([ref]) if name.end_with?('.swift')
  end
  extension.build_configurations.each do |config|
    config.build_settings['PRODUCT_BUNDLE_IDENTIFIER'] = 'ir.umbrella.vpn.PacketTunnel'
    config.build_settings['INFOPLIST_FILE'] = 'PacketTunnel/Info.plist'
    config.build_settings['CODE_SIGN_ENTITLEMENTS'] = 'PacketTunnel/PacketTunnel.entitlements'
    config.build_settings['SWIFT_VERSION'] = '5.0'
    config.build_settings['IPHONEOS_DEPLOYMENT_TARGET'] = '15.0'
    config.build_settings['MARKETING_VERSION'] = '1.1.8'
    config.build_settings['CURRENT_PROJECT_VERSION'] = '28'
    config.build_settings['CODE_SIGNING_ALLOWED'] = 'NO'
  end
  core = group.new_reference('../Frameworks/HiddifyCore.xcframework')
  extension.frameworks_build_phase.add_file_reference(core)
  embed_core = extension.new_copy_files_build_phase('Embed Frameworks')
  embed_core.symbol_dst_subfolder_spec = :frameworks
  embed_core.add_file_reference(core)
  extension.build_configurations.each do |config|
    config.build_settings['FRAMEWORK_SEARCH_PATHS'] = '$(inherited) $(PROJECT_DIR)/Frameworks'
    config.build_settings['LD_RUNPATH_SEARCH_PATHS'] = '$(inherited) @executable_path/Frameworks @executable_path/../../Frameworks'
  end
  runner.add_dependency(extension)
  embed = runner.new_copy_files_build_phase('Embed Foundation Extensions')
  embed.symbol_dst_subfolder_spec = :plug_ins
  embed.add_file_reference(extension.product_reference)
end

runner.build_configurations.each do |config|
  config.build_settings['CODE_SIGN_ENTITLEMENTS'] = 'Runner/Runner.entitlements'
end
project.save
puts 'PacketTunnel target ready'
