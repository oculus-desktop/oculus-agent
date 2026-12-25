project('@APP_ID@', 'vala', 'c')

executable(
    meson.project_name(),
    'src/Application.vala',
    'src/Look.vala',
    dependencies: [dependency('gtk4'), dependency('granite-9')],
    install: true
)
install_data(
    'data/app.desktop',
    install_dir: get_option('datadir') / 'applications',
    rename: meson.project_name() + '.desktop'
)
install_data(
    'data/app.metainfo.xml',
    install_dir: get_option('datadir') / 'metainfo',
    rename: meson.project_name() + '.metainfo.xml'
)
install_data(
    'data/icon.svg',
    install_dir: get_option('datadir') / 'icons' / 'hicolor' / 'scalable' / 'apps',
    rename: meson.project_name() + '.svg'
)
