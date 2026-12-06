plugins {
    `kotlin-dsl`
}

// The one place the Android and Kotlin Gradle plugin versions are set for every flauk app.
dependencies {
    implementation("com.android.tools.build:gradle:9.5.3")
    implementation("org.jetbrains.kotlin:kotlin-gradle-plugin:2.5.0")
}

gradlePlugin {
    plugins {
        create("flauk") {
            id = "flauk.android"
            implementationClass = "FlaukPlugin"
        }
    }
}
