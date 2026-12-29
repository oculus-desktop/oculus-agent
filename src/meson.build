executable(
    'oculus-agent',
    'Agents.vala',
    'Bridge.vala',
    'Choice.vala',
    'LocalGate.vala',
    'ModelCatalog.vala',
    'Local.vala',
    'Provision.vala',
    'Cabinet.vala',
    'Request.vala',
    'Session.vala',
    'Snapshot.vala',
    'SnapshotGate.vala',
    'Spawn.vala',
    'Ask.vala',
    'AskProxy.vala',
    'AskKeyring.vala',
    'Usage.vala',
    'Tasks.vala',
    'TaskSandbox.vala',
    'TaskParts.vala',
    'Skills.vala',
    'Main.vala',
    dependencies: deps,
    install: true
)
# The question asked before an app's first task
executable(
    'oculus-agent-consent',
    'Consent.vala',
    dependencies: [dependency('gtk4'), dependency('granite-7')],
    install: true
)
