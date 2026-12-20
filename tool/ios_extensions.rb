# Run only in the extended build's disposable checkout. Keep the default
# Runner target independent of extension provisioning and App Groups.
require 'xcodeproj'

Dir.chdir(File.expand_path('../ios', __dir__))
project = Xcodeproj::Project.open('Runner.xcodeproj')
host = project.targets.find { |target| target.name == 'Runner' }
abort 'Extension targets already present' if project.targets.any? { |t| t.name.end_with?('Extension') }

def enable_shared_data(target)
  target.build_configurations.each do |config|
    config.build_settings['SWIFT_ACTIVE_COMPILATION_CONDITIONS'] = '$(inherited) NEWCLASS_EXTENDED'
    config.build_settings['CODE_SIGN_ENTITLEMENTS'] = 'Shared/NewClass.entitlements'
  end
end

enable_shared_data(host)
embed = host.new_copy_files_build_phase('Embed App Extensions')
embed.dst_subfolder_spec = '13'
host.build_phases.move_from(host.build_phases.length - 1, 0)

version = File.read('../pubspec.yaml').match(/^version: (\d+\.\d+\.\d+)\+(\d+)$/)
{
  'WidgetExtension' => %w[Shared/IOSGroup.swift Shared/CampusModels.swift],
  'ShareExtension' => %w[Shared/IOSGroup.swift]
}.each do |name, shared|
  target = project.new_target(:app_extension, name, :ios, '15.0')
  group = project.main_group.new_group(name, name)
  group.new_file('Info.plist')
  files = Dir.glob("#{name}/*.swift").sort.map { |f| group.new_file(File.basename(f)) }
  shared.each do |file|
    files << project.files.find { |ref| ref.path == file }
  end
  target.add_file_references(files)
  enable_shared_data(target)
  target.build_configurations.each do |config|
    config.build_settings.merge!(
      'PRODUCT_BUNDLE_IDENTIFIER' => "com.adnogpu.newclass.#{name}",
      'PRODUCT_NAME' => '$(TARGET_NAME)',
      'INFOPLIST_FILE' => "#{name}/Info.plist",
      'CURRENT_PROJECT_VERSION' => ENV.fetch('IOS_BUILD_NUMBER', version[2]),
      'MARKETING_VERSION' => version[1],
      'FLUTTER_BUILD_NAME' => version[1],
      'FLUTTER_BUILD_NUMBER' => ENV.fetch('IOS_BUILD_NUMBER', version[2]),
      'APPLICATION_EXTENSION_API_ONLY' => 'YES',
      'TARGETED_DEVICE_FAMILY' => '1,2',
      'LD_RUNPATH_SEARCH_PATHS' => '$(inherited) @executable_path/Frameworks @executable_path/../../Frameworks',
      'SKIP_INSTALL' => 'YES', 'SWIFT_VERSION' => '5.0'
    )
  end
  host.add_dependency(target)
  embed.add_file_reference(target.product_reference).settings = { 'ATTRIBUTES' => ['RemoveHeadersOnCopy'] }
end
project.save
