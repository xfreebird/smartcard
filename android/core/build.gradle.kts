import org.jetbrains.kotlin.gradle.dsl.JvmTarget

// Pure Kotlin/JVM port of the MoldSign core (no Android dependencies), see docs/09-architecture.md.
plugins {
    alias(libs.plugins.kotlin.jvm)
    `java-library`
    // The phone-signer "test computer" is shared with the app's tests (src/testFixtures).
    `java-test-fixtures`
    jacoco
}

val collectCoverage = providers.gradleProperty("sonarCoverage").orNull == "true"
jacoco { toolVersion = libs.versions.jacoco.get() }

tasks.jacocoTestReport {
    dependsOn(tasks.test)
    reports { xml.required.set(true) }
}

java {
    sourceCompatibility = JavaVersion.VERSION_17
    targetCompatibility = JavaVersion.VERSION_17
}

kotlin {
    compilerOptions {
        jvmTarget.set(JvmTarget.JVM_17)
    }
}

dependencies {
    // StateFlow for SigningService.readerState / progress (pure JVM, no Android).
    api(libs.kotlinx.coroutines.core)
    implementation("org.bouncycastle:bcprov-jdk18on:1.86")
    implementation("org.bouncycastle:bctls-jdk18on:1.86")

    testImplementation(libs.junit)
    testImplementation("org.bouncycastle:bcpkix-jdk18on:1.86")
    // The simulated card checks the commands it receives with JUnit assertions.
    testFixturesImplementation(libs.junit)
    // The synthetic Romanian identity card (TestCeiCard) runs PACE on a brainpool curve the JDK no longer has.
    testFixturesImplementation("org.bouncycastle:bcprov-jdk18on:1.86")
    // Virtual time for the phone-signer session deadlines.
    testImplementation(libs.kotlinx.coroutines.test)
}

// Single source of truth for the bridge allow-list: package spec/bridge/allowed-origins.properties
// into the jar as md/moldsign/core/allowed-origins.properties (BridgeOriginPolicy.bundled()).
tasks.processResources {
    from(rootProject.file("../swift/MoldSignKit/Sources/MoldSignKit/Resources/PDFStamp")) { into("md/moldsign/core/pdfstamp") }
    from(rootProject.file("../spec/bridge/allowed-origins.properties")) {
        into("md/moldsign/core")
    }
    // The two authorities that issue Romanian CEI certificates (RomanianTrust), shared with the Swift core.
    from(rootProject.file("../swift/MoldSignKit/Sources/MoldSignKit/Resources")) {
        include("RO-CEI-root.der", "RO-CEI-sub.der")
        into("md/moldsign/core/cei")
    }
    // The vendor localhost.cts.md TLS identity for the bridge's HTTPS listener (BridgeTls), shared with the Apple apps.
    from(rootProject.file("../swift/MoldSignKit/Resources/localhost.p12")) {
        into("md/moldsign/core")
    }
}

tasks.test {
    extensions.configure<JacocoTaskExtension> { isEnabled = collectCoverage }
    // Hint for VectorFiles: the repo root holds spec/vectors/. The loader also walks up from the
    // working directory, so running the tests from an IDE works without this property.
    systemProperty("moldsign.repoRoot", rootProject.projectDir.parentFile.absolutePath)
    testLogging {
        events("passed", "skipped", "failed")
        exceptionFormat = org.gradle.api.tasks.testing.logging.TestExceptionFormat.FULL
    }
}
