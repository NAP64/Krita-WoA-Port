#!/usr/bin/env python3
"""Checkpointing wrapper around run-ci-build.py, used by both the Linux
(build-deps-resumable.sh) and Windows (build-deps-resumable.ps1) drivers.

seed-package-registry.py invokes run-ci-build.py from its own directory, so
the drivers copy the krita-ci-utilities tree, rename the real script to
run-ci-build-real.py and install this file under the original name.

Behaviour:
  * projects with a marker under $KRITACI_STATE_DIR/done/ are skipped,
  * if $KRITACI_DEADLINE_EPOCH has passed, exit 75 before starting the next
    project (the seed aborts; the driver turns that into a clean checkpoint),
  * after a successful project, write its marker and delete its build tree
    to stay within the runner's disk quota.
"""
import os, shutil, subprocess, sys, time

args = sys.argv[1:]


def flag(name):
    for i, a in enumerate(args):
        if a == name and i + 1 < len(args):
            return args[i + 1]
    return None


project = flag('--project')
if project is None:
    # Not a per-project invocation, run through unchanged.
    real = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'run-ci-build-real.py')
    sys.exit(subprocess.call([sys.executable, '-u', real] + args))

state = os.environ['KRITACI_STATE_DIR']
done = os.path.join(state, 'done', project)
if os.path.exists(done):
    print('## CI-WRAP: %s already built, skipping' % project)
    sys.exit(0)

if time.time() > int(os.environ['KRITACI_DEADLINE_EPOCH']):
    print('## CI-WRAP: time budget exhausted before %s' % project)
    sys.exit(75)

real = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'run-ci-build-real.py')
rc = subprocess.call([sys.executable, '-u', real] + args)
if rc == 0:
    open(done, 'w').close()
    work = os.environ.get('KDECI_WORKDIR_PATH')
    if work:
        shutil.rmtree(os.path.join(work, project), ignore_errors=True)
sys.exit(rc)
