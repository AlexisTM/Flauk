import com.android.build.api.dsl.ApplicationExtension
import com.android.build.api.variant.ApplicationAndroidComponentsExtension
import org.gradle.api.GradleException
import org.gradle.api.JavaVersion
import org.gradle.api.Plugin
import org.gradle.api.Project
import org.gradle.api.initialization.Settings
import org.jetbrains.kotlin.gradle.dsl.JvmTarget
import org.jetbrains.kotlin.gradle.dsl.KotlinAndroidProjectExtension
import java.io.File
import java.util.Properties

/**
 * Applied from an app's android/settings.gradle.kts. Puts AGP and the Kotlin plugin on the
 * build classpath at flauk's versions, and gives the app module flauk's signing, Java 17
 * and release ABI filtering. The app's own build.gradle.kts can still override any of it.
 */
class FlaukPlugin : Plugin<Settings> {
    override fun apply(settings: Settings) {
        val appDir = settings.settingsDir.parentFile
        val root = flaukRoot(settings.settingsDir)
        val name = pubspecName(appDir)
        settings.gradle.beforeProject {
            pluginManager.withPlugin("com.android.application") { configureApp(this@beforeProject, root, appDir, name) }
        }
    }

    private fun configureApp(project: Project, root: File, appDir: File, name: String) {
        val android = project.extensions.getByType(ApplicationExtension::class.java)
        android.compileOptions {
            sourceCompatibility = JavaVersion.VERSION_17
            targetCompatibility = JavaVersion.VERSION_17
        }
        project.pluginManager.withPlugin("org.jetbrains.kotlin.android") {
            project.extensions.getByType(KotlinAndroidProjectExtension::class.java)
                .compilerOptions.jvmTarget.set(JvmTarget.JVM_17)
        }

        val signing = Signing.find(root, appDir, name)
        val problem = signing?.problem()
        if (signing != null && problem == null) {
            val release = android.signingConfigs.create("flauk") {
                storeFile = signing.storeFile()
                storePassword = signing.props.getProperty("storePassword")
                keyAlias = signing.props.getProperty("keyAlias")
                keyPassword = signing.props.getProperty("keyPassword")
            }
            android.buildTypes.getByName("release").signingConfig = release
        } else {
            android.buildTypes.getByName("release").signingConfig = android.signingConfigs.getByName("debug")
        }

        // Checked only when a release task runs, so a broken key never blocks debug builds.
        project.gradle.taskGraph.whenReady {
            if (allTasks.none { it.project == project && it.name.contains("Release") }) return@whenReady
            problem?.let { throw GradleException(it) }
            if (signing == null) {
                project.logger.warn("flauk: no signing properties for $name, release is signed with the debug key")
            } else {
                project.logger.lifecycle("flauk: signing $name with ${signing.file}")
            }
        }

        // Release keeps only the ABIs Flutter built: a plugin library without libflutter.so crashes on launch.
        val flutterAbis = mapOf("android-arm" to "armeabi-v7a", "android-arm64" to "arm64-v8a", "android-x64" to "x86_64")
        val built = (project.findProperty("target-platform") as String?)
            ?.split(',')?.mapNotNull { flutterAbis[it.trim()] }?.toSet()
        if (built != null) {
            val components = project.extensions.getByType(ApplicationAndroidComponentsExtension::class.java)
            components.onVariants(components.selector().withBuildType("release")) { variant ->
                variant.packaging.jniLibs.excludes.addAll(
                    (listOf("armeabi-v7a", "arm64-v8a", "x86", "x86_64") - built).map { "lib/$it/**" },
                )
            }
        }
    }

    private fun flaukRoot(start: File): File =
        generateSequence(start) { it.parentFile }.firstOrNull { File(it, "android/build-logic/settings.gradle.kts").isFile }
            ?: throw GradleException("flauk: no flauk checkout above $start")

    private fun pubspecName(appDir: File): String =
        File(appDir, "pubspec.yaml").takeIf { it.isFile }?.readLines()
            ?.firstNotNullOfOrNull { Regex("""^name:\s*(\S+)""").find(it)?.groupValues?.get(1) }
            ?: appDir.name
}

/** The same lookup order as tool/signing.sh. */
private class Signing(val file: File, val props: Properties) {
    fun storeFile(): File = File(props.getProperty("storeFile")).let { if (it.isAbsolute) it else File(file.parentFile, it.path) }

    fun problem(): String? =
        listOf("storeFile", "storePassword", "keyAlias", "keyPassword").firstOrNull { props.getProperty(it).isNullOrBlank() }
            ?.let { "flauk: $file is missing $it" }
            ?: storeFile().takeIf { !it.isFile }?.let { "flauk: $file storeFile not found: $it" }

    companion object {
        fun find(root: File, appDir: File, name: String): Signing? {
            val candidates = listOfNotNull(
                System.getenv("FLAUK_SIGNING")?.takeIf { it.isNotBlank() }?.let(::File),
                File(appDir, "android/key.properties"),
                File(root, "signing/$name.properties"),
                File(root, "signing/default.properties"),
            )
            val file = candidates.firstOrNull { it.isFile } ?: return null
            return Signing(file, Properties().apply { file.inputStream().use { load(it) } })
        }
    }
}
