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

  environment {
    CI = 'true'
    // The container runs as the Jenkins user, whose HOME is not writable; keep .NET's state in folders of
    // its own under /tmp, apart from /tmp/.dotnet, where .NET keeps its named mutexes.
    HOME = '/tmp/home'
    DOTNET_CLI_HOME = '/tmp/dotnet-cli'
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
              sh 'dotnet test'
            }
          }
        }

        stage('Build') {
          steps {
            dir('apps/windows') {
              // A tag's version is the tag (v0.3.0 → 0.3.0); anything else is a numbered dev build.
              sh '''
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
