package md.moldsign.app.testing

import android.app.Application
import androidx.core.content.FileProvider
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.ViewModelStore
import androidx.lifecycle.viewmodel.initializer
import androidx.lifecycle.viewmodel.viewModelFactory
import md.moldsign.app.application.AppContainer
import md.moldsign.app.application.DocumentAccess
import md.moldsign.app.presentation.MainViewModel

/**
 * Robolectric gives each test a new Application and data directory but keeps library statics: FileProvider
 * caches its path roots per authority, and AndroidViewModelFactory keeps the first Application it saw.
 */
fun resetStaticAndroidState() {
    val cache = FileProvider::class.java.getDeclaredField("sCache").apply { isAccessible = true }.get(null) as MutableMap<*, *>
    synchronized(cache) { cache.clear() }
    ViewModelProvider.AndroidViewModelFactory::class.java.getDeclaredField("_instance").apply { isAccessible = true }.set(null, null)
}

/** Give tests without an activity the same view-model teardown as an activity finishing. */
fun ViewModelStore.mainViewModel(app: Application, documents: DocumentAccess, container: AppContainer): MainViewModel =
    ViewModelProvider(this, viewModelFactory {
        initializer { MainViewModel(app, documents, container) }
    })[MainViewModel::class.java]
