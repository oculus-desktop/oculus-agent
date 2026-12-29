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

# Declared here, above the sources it compiles
ask_parts_test = executable(
    'ask-parts-test',
    'tests/ask-parts-test.vala', 'src/AskProxy.vala', 'src/AskKeyring.vala',
    dependencies: deps,
    build_by_default: false
)
test('ask-parts', ask_parts_test, protocol: 'tap')

cabinet_test = executable(
    'cabinet-test',
    'tests/cabinet-test.vala', 'src/Cabinet.vala',
    dependencies: deps,
    build_by_default: false
)
test('cabinet', cabinet_test, protocol: 'tap')

request_test = executable(
    'request-test',
    'tests/request-test.vala', 'src/Request.vala',
    dependencies: deps,
    build_by_default: false
)
test('request', request_test, protocol: 'tap')

snapshot_test = executable(
    'snapshot-test',
    'tests/snapshot-test.vala', 'tests/fake-strata.vala', 'src/Snapshot.vala',
    dependencies: deps,
    build_by_default: false
)
test('snapshot', snapshot_test, protocol: 'tap')

snapshot_gate_test = executable(
    'snapshot-gate-test',
    'tests/snapshot-gate-test.vala', 'tests/fake-strata.vala', 'src/Snapshot.vala', 'src/SnapshotGate.vala',
    'src/Provision.vala', 'src/Agents.vala', 'src/Spawn.vala',
    include_directories: include_directories('src'),
    dependencies: deps,
    build_by_default: false
)
test('snapshot-gate', snapshot_gate_test, protocol: 'tap')

usage_test = executable(
    'usage-test',
    'tests/usage-test.vala', 'src/Usage.vala', 'src/Provision.vala', 'src/Agents.vala', 'src/Spawn.vala',
    include_directories: include_directories('src'),
    dependencies: deps,
    build_by_default: false
)
test('usage', usage_test, protocol: 'tap', timeout: 120,
     env: ['USAGE_TEST_CATALOG=' + meson.project_source_root() / 'data' / 'agents.json'])

task_parts_test = executable(
    'task-parts-test',
    'tests/task-parts-test.vala', 'src/TaskParts.vala',
    dependencies: deps,
    build_by_default: false
)
test('task-parts', task_parts_test, protocol: 'tap')

tasks_test = executable(
    'tasks-test',
    'tests/tasks-test.vala',
    dependencies: deps,
    build_by_default: false
)
test('tasks', tasks_test, protocol: 'tap', timeout: 180,
     env: ['TASKS_TEST_AGENT=' + meson.project_build_root() / 'src' / 'oculus-agent',
           'TASKS_TEST_SOURCE=' + meson.project_source_root()])

models_test = executable(
    'models-test',
    'tests/models-test.vala', 'src/Choice.vala', 'src/ModelCatalog.vala', 'src/LocalGate.vala', 'src/Local.vala',
    'src/Bridge.vala', 'src/Session.vala', 'src/Agents.vala', 'src/Provision.vala', 'src/Spawn.vala',
    'src/TaskParts.vala',
    include_directories: include_directories('src'),
    dependencies: deps,
    build_by_default: false
)
test('models', models_test, protocol: 'tap', timeout: 60,
     env: ['MODELS_TEST_CATALOG=' + meson.project_source_root() / 'data' / 'agents.json'])
