install_data('com.oculusdesktop.agent.gschema.xml', install_dir: datadir / 'glib-2.0' / 'schemas')
install_data('com.oculusdesktop.agent.desktop.in', install_dir: datadir / 'applications', rename: 'com.oculusdesktop.agent.desktop')
gnome.post_install(glib_compile_schemas: true)
install_data('com.oculusdesktop.agent.url.desktop.in', install_dir: datadir / 'applications', rename: 'com.oculusdesktop.agent.url.desktop')
