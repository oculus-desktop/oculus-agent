install_data('agents.json', install_dir: datadir / 'oculus-agent')
install_data('com.oculusdesktop.agent.gschema.xml', install_dir: datadir / 'glib-2.0' / 'schemas')
install_data('com.oculusdesktop.agent.desktop.in', install_dir: datadir / 'applications', rename: 'com.oculusdesktop.agent.desktop')
gnome.post_install(glib_compile_schemas: true)
install_data('com.oculusdesktop.agent.url.desktop.in', install_dir: datadir / 'applications', rename: 'com.oculusdesktop.agent.url.desktop')
install_data('task-tools.json', install_dir: datadir / 'oculus-agent')
configure_file(
    input: 'com.oculusdesktop.AgentTasks.service.in',
    output: 'com.oculusdesktop.AgentTasks.service',
    configuration: {'bindir': prefix / get_option('bindir')},
    install_dir: datadir / 'dbus-1' / 'services'
)
