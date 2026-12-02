//go:build e2e
// +build e2e

/*
Copyright 2026.

Licensed under the Apache License, Version 2.0 (the "License");
you may not use this file except in compliance with the License.
You may obtain a copy of the License at

    http://www.apache.org/licenses/LICENSE-2.0

Unless required by applicable law or agreed to in writing, software
distributed under the License is distributed on an "AS IS" BASIS,
WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
See the License for the specific language governing permissions and
limitations under the License.
*/

package e2e

import (
	"fmt"
	"os"
	"testing"

	. "github.com/onsi/ginkgo/v2"
	. "github.com/onsi/gomega"

	"github.com/fire-ant/dagger-kubebuilder/test/utils"
)

var (
	// Optional Environment Variables:
	// - CERT_MANAGER_INSTALL_SKIP=true: Skips CertManager installation during test setup.
	// These variables are useful if CertManager is already installed, avoiding
	// re-installation and conflicts.
	skipCertManagerInstall = os.Getenv("CERT_MANAGER_INSTALL_SKIP") == "true"
	// isCertManagerAlreadyInstalled will be set true when CertManager CRDs be found on the cluster
	isCertManagerAlreadyInstalled = false

	// Required: the suite tests a build, it does not make one. `dagger call kubebuilder e2e` sets both against
	// an ephemeral k3s cluster; to run it against another cluster, push an image the cluster can pull and render
	// the installer for it (`dagger call kubebuilder installer --img=<ref> export --path=install.yaml`).
	// - E2E_IMAGE=<ref>: the controller image the installer deploys.
	projectImage = os.Getenv("E2E_IMAGE")
	// - E2E_INSTALLER=<path>: the rendered install YAML, applied before the specs and deleted after them.
	installerPath = os.Getenv("E2E_INSTALLER")
)

// TestE2E runs the end-to-end (e2e) test suite for the project. These tests execute in an isolated,
// temporary environment to validate project changes with the purpose of being used in CI jobs.
// It runs against the cluster of the current kube context with a prebuilt image and installer (E2E_IMAGE,
// E2E_INSTALLER), and installs CertManager unless CERT_MANAGER_INSTALL_SKIP=true.
func TestE2E(t *testing.T) {
	RegisterFailHandler(Fail)
	_, _ = fmt.Fprintf(GinkgoWriter, "Starting dagger-kubebuilder integration test suite\n")
	RunSpecs(t, "e2e suite")
}

var _ = BeforeSuite(func() {
	ExpectWithOffset(1, projectImage).NotTo(BeEmpty(),
		"E2E_IMAGE is not set: run the suite with `dagger call kubebuilder e2e`")
	ExpectWithOffset(1, installerPath).NotTo(BeEmpty(),
		"E2E_INSTALLER is not set: run the suite with `dagger call kubebuilder e2e`")
	_, _ = fmt.Fprintf(GinkgoWriter, "Testing image %s with installer %s\n", projectImage, installerPath)

	// The tests-e2e are intended to run on a temporary cluster that is created and destroyed for testing.
	// To prevent errors when tests run in environments with CertManager already installed,
	// we check for its presence before execution.
	// Setup CertManager before the suite if not skipped and if not already installed
	if !skipCertManagerInstall {
		By("checking if cert manager is installed already")
		isCertManagerAlreadyInstalled = utils.IsCertManagerCRDsInstalled()
		if !isCertManagerAlreadyInstalled {
			_, _ = fmt.Fprintf(GinkgoWriter, "Installing CertManager...\n")
			Expect(utils.InstallCertManager()).To(Succeed(), "Failed to install CertManager")
		} else {
			_, _ = fmt.Fprintf(GinkgoWriter, "WARNING: CertManager is already installed. Skipping installation...\n")
		}
	}
})

var _ = AfterSuite(func() {
	// Teardown CertManager after the suite if not skipped and if it was not already installed
	if !skipCertManagerInstall && !isCertManagerAlreadyInstalled {
		_, _ = fmt.Fprintf(GinkgoWriter, "Uninstalling CertManager...\n")
		utils.UninstallCertManager()
	}
})
