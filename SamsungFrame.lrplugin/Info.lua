return {
	LrSdkVersion = 13.0,
	LrSdkMinimumVersion = 10.0,
	LrToolkitIdentifier = 'local.samsungframe.exporter',
	LrPluginName = 'Samsung Frame',
	LrExportServiceProvider = {
		{ title = 'Samsung Frame', file = 'FrameExportServiceProvider.lua' },
		{ title = 'Samsung Frame TV', file = 'FramePublishServiceProvider.lua' },
	},
	VERSION = { major = 1, minor = 1, revision = 1 },
}
