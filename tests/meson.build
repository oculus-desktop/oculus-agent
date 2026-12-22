test_script = find_program('run-test.sh', required: false)
if test_script.found()
    test('launcher', test_script, args: [meson.project_build_root() / 'src' / 'oculus-agent'])
endif
