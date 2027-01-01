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
    config.build_settings['MARKETING_VERSION'] = '1.1.10'
    config.build_settings['CURRENT_PROJECT_VERSION'] = '30'
    config.build_settings['CODE_SIGNING_ALLOWED'] = 'NO'
  end
  package = project.root_object.package_references.find do |ref|
    ref.respond_to?(:relative_path) && ref.relative_path == 'Frameworks/HiddifyCore'
  end
  unless package
    package = project.new(Xcodeproj::Project::Object::XCLocalSwiftPackageReference)
    package.relative_path = 'Frameworks/HiddifyCore'
    project.root_object.package_references << package
  end
  product = extension.package_product_dependencies.find { |dep| dep.product_name == 'HiddifyCore' }
  unless product
    product = project.new(Xcodeproj::Project::Object::XCSwiftPackageProductDependency)
    product.product_name = 'HiddifyCore'
    extension.package_product_dependencies << product
    build_file = project.new(Xcodeproj::Project::Object::PBXBuildFile)
    build_file.product_ref = product
    extension.frameworks_build_phase.files << build_file
  end
  extension.build_configurations.each do |config|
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
