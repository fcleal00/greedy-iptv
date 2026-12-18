// 📘 settings.gradle.kts: diz ao Gradle (o "montador" do Android) onde baixar as peças e qual módulo montar (app).
pluginManagement {
    repositories { google(); mavenCentral(); gradlePluginPortal() }
}
dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)
    repositories { google(); mavenCentral() }
}
rootProject.name = "GreedyTV"
include(":app")
