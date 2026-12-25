project(
    'com.oculusdesktop.agent',
    'vala', 'c',
    version: '27.0'
)

gnome = import('gnome')

prefix = get_option('prefix')
datadir = prefix / get_option('datadir')

deps = [
    dependency('glib-2.0'),
    dependency('gobject-2.0'),
    dependency('gio-2.0'),
    dependency('gio-unix-2.0'),
    dependency('json-glib-1.0'),
    dependency('libsoup-3.0'),
    dependency('libsecret-1'),
    meson.get_compiler('vala').find_library('posix'),
]

subdir('data')
install_subdir('skills', install_dir: datadir / 'oculus')
subdir('src')
subdir('tests')
