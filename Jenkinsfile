// CI on https://jenkins.woutervm.com (folder wotta → seseragi). The Windows app builds and tests in the
// .NET SDK image plus NSIS (apps/windows/ci/Dockerfile), so the Jenkins server needs nothing but Docker.
// The macOS app needs a Mac to build and isn't covered here.
//
// A v* tag (v0.3.0) also publishes the setup program and a portable zip on that tag's GitHub release.
// That needs the Jenkins credential "github-seseragi-releases": a secret text holding a GitHub token
// with Contents: read and write on wotta/seseragi.
pipeline {
  agent none

  options {
    buildDiscarder(logRotator(numToKeepStr: '30', artifactNumToKeepStr: '10'))
    // A newer push to the same branch or PR replaces the running build.
    disableConcurrentBuilds(abortPrevious: true)
    timeout(time: 30, unit: 'MINUTES')
  }

  // .NET keeps named mutexes under the temp folder. /tmp in the build container is shared with the
  // Jenkins container (--volumes-from), where it may belong to someone else, so every dotnet step sets
  // TMPDIR to a folder in the job's own workspace.
  environment {
    CI = 'true'
    // The container runs as the Jenkins user, whose HOME is not writable; keep .NET's state elsewhere.
    HOME = '/tmp'
    DOTNET_CLI_HOME = '/tmp'
    DOTNET_CLI_TELEMETRY_OPTOUT = '1'
    DOTNET_NOLOGO = '1'
    // NuGet downloads shared by all builds on the jenkins_home volume.
    NUGET_PACKAGES = '/var/jenkins_home/caches/nuget'
  }

  stages {
    stage('Windows') {
      agent {
        dockerfile {
          dir 'apps/windows/ci'
        }
      }
      stages {
        stage('Tests') {
          steps {
            dir('apps/windows') {
              sh '''
                export TMPDIR="$WORKSPACE/.tmp" && mkdir -p "$TMPDIR"
                # Temporary: find the call that makes dotnet's NuGet-Migrations mutex fail in this container.
                strace -f -o "$TMPDIR/strace.txt" -e trace=%file,%desc,%ipc dotnet --version || true
                echo "--- failed calls:"
                grep -E '= -1 E' "$TMPDIR/strace.txt" | grep -vE 'ENOENT \(No such file' | tail -40 || true
                echo "--- around the mutex:"
                grep -n -iE 'NuGet-Migrations|\.dotnet/(shm|lockfiles)' "$TMPDIR/strace.txt" | tail -30 || true
                echo "--- mounts:"
                grep -E ' (/tmp|/var/jenkins_home|/dev/shm) ' /proc/self/mounts || true
                dotnet test
              '''
            }
          }
        }

        stage('Build') {
          steps {
            dir('apps/windows') {
              // A tag's version is the tag (v0.3.0 → 0.3.0); anything else is a numbered dev build.
              sh '''
                export TMPDIR="$WORKSPACE/.tmp" && mkdir -p "$TMPDIR"
                if [ -n "${TAG_NAME:-}" ]; then
                  version="${TAG_NAME#v}"
                else
                  version="$(sed -n 's:.*<Version>\\(.*\\)</Version>.*:\\1:p' Directory.Build.props)-dev.${BUILD_NUMBER}"
                fi
                scripts/build.sh --installer --zip --version "$version"
              '''
            }
          }
          post {
            success {
              archiveArtifacts artifacts: 'apps/windows/dist/Seseragi-Setup-*.exe, apps/windows/dist/Seseragi-*-windows-x64.zip', fingerprint: true
            }
          }
        }

        stage('Release') {
          when {
            tag pattern: 'v*', comparator: 'GLOB'
          }
          steps {
            dir('apps/windows') {
              withCredentials([string(credentialsId: 'github-seseragi-releases', variable: 'GITHUB_TOKEN')]) {
                sh 'ci/publish-release.sh "$TAG_NAME" dist/Seseragi-Setup-*.exe dist/Seseragi-*-windows-x64.zip'
              }
            }
          }
        }
      }
    }
  }
}
