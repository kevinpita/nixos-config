'use strict';

// TLS unpinning script for the owner's own Android apps.
// Loaded by scripts/unpin-all.py for third-party app processes or explicitly
// with lab-unpin <package-id>.
//
// Hooks Conscrypt/JSSE trust checks, native OpenSSL/BoringSSL verification
// symbols, and OkHttp certificate pinning. R8-obfuscated OkHttp pinner
// classes are discovered at runtime by scanning loaded classes for the
// `certificatePinner` field that OkHttp keeps even when classes are renamed.
// Apps with custom native pinning, certificate transparency checks, or
// root/emulator detection can still refuse traffic and need dedicated hooks.

const loggedOnce = {};

function log(message) {
  console.log('[ssl-unpin] ' + message);
}

function logOnce(key, message) {
  if (loggedOnce[key]) {
    return;
  }
  loggedOnce[key] = true;
  log(message);
}

function safe(label, fn) {
  try {
    fn();
  } catch (err) {
    log(label + ': ' + err);
  }
}

function hookAllOverloads(cls, methodName, replacement) {
  const method = cls[methodName];
  if (!method) {
    return false;
  }
  method.overloads.forEach(function (overload) {
    overload.implementation = replacement;
  });
  return true;
}

const hookedPinners = {};
const pinnerClasses = {};
let scanning = false;
let scanAttempts = 0;
let pinnerFound = false;
let verifyScanAttempted = false;

function hookPinnerWrapper(wrapper, label) {
  let hooked = false;
  ['check', 'check$okhttp'].forEach(function (methodName) {
    if (wrapper[methodName]) {
      wrapper[methodName].overloads.forEach(function (overload) {
        overload.implementation = function () {
          logOnce(label + '.' + methodName, label + '.' + methodName);
        };
      });
      hooked = true;
    }
  });

  // Obfuscated OkHttp CertificatePinner: hook void methods that take a
  // String (host), such as the single check(String, ...) method.
  try {
    const cls = wrapper.class;
    cls.getDeclaredMethods().forEach(function (method) {
      const name = String(method.getName());
      if (name === 'check' || name === 'check$okhttp') {
        return;
      }
      if (String(method.getReturnType().getName()) !== 'void') {
        return;
      }
      const hasString = method.getParameterTypes().some(function (param) {
        return String(param.getName()) === 'java.lang.String';
      });
      if (!hasString || !wrapper[name]) {
        return;
      }
      wrapper[name].overloads.forEach(function (overload) {
        overload.implementation = function () {
          logOnce(label + '.' + name, label + '.' + name);
        };
      });
      hooked = true;
    });
  } catch (err) {
    log(label + ' scan: ' + err);
  }

  if (hooked) {
    log('hooked OkHttp pinner ' + label);
  }
  return hooked;
}

function getAppLoader() {
  try {
    const ActivityThread = Java.use('android.app.ActivityThread');
    const app = ActivityThread.currentApplication();
    if (app) {
      return app.getClassLoader();
    }
  } catch (err) {
    // Fall through to class loader enumeration.
  }
  const loaders = [];
  Java.enumerateClassLoaders({
    onMatch: function (loader) {
      loaders.push(loader);
    },
    onComplete: function () {},
  });
  // The application's PathClassLoader is normally the last one created.
  return loaders.length > 0 ? loaders[loaders.length - 1] : null;
}

function scanForPinners() {
  if (scanning || pinnerFound || scanAttempts >= 8) {
    return;
  }
  scanning = true;
  scanAttempts++;
  try {
    const loader = getAppLoader();
    if (!loader) {
      scanning = false;
      return;
    }
    const factory = Java.ClassFactory.get(loader);
    const candidates = [];
    Java.enumerateLoadedClasses({
      onMatch: function (name) {
        if (/CertificatePinner/i.test(name) || /^[A-Za-z_$][A-Za-z0-9_$]{0,4}$/.test(name)) {
          candidates.push(name);
        }
      },
      onComplete: function () {
        try {
          candidates.forEach(function (name) {
            if (pinnerClasses[name]) {
              return;
            }
            pinnerClasses[name] = true;
            try {
              const wrapper = factory.use(name);
              if (/CertificatePinner/i.test(name)) {
                if (!hookedPinners[name]) {
                  hookedPinners[name] = true;
                  if (hookPinnerWrapper(wrapper, name)) {
                    pinnerFound = true;
                  }
                }
              }
              wrapper.class.getDeclaredFields().forEach(function (field) {
                const fieldName = String(field.getName());
                if (!/pinner/i.test(fieldName)) {
                  return;
                }
                const fieldType = field.getType();
                const typeName = String(fieldType.getName());
                if (!hookedPinners[typeName]) {
                  hookedPinners[typeName] = true;
                  const pinnerWrapper = factory.use(typeName);
                  log('discovered ' + fieldName + ' in ' + name + ' -> ' + typeName);
                  if (hookPinnerWrapper(pinnerWrapper, typeName)) {
                    pinnerFound = true;
                  }
                }
              });
            } catch (err) {
              // Some loaded classes cannot be wrapped; ignore them.
            }
          });
        } finally {
          scanning = false;
        }
      },
    });
  } catch (err) {
    scanning = false;
    log('scan: ' + err);
  }
}

Java.performNow(function () {
  // Conscrypt TrustManagerImpl: skip chain verification and return the chain.
  safe('TrustManagerImpl', function () {
    const TrustManagerImpl = Java.use('com.android.org.conscrypt.TrustManagerImpl');
    const verifyChain = TrustManagerImpl.verifyChain;
    if (verifyChain) {
      verifyChain.overloads.forEach(function (overload) {
        overload.implementation = function () {
          logOnce('TrustManagerImpl.verifyChain', 'TrustManagerImpl.verifyChain');
          if (!pinnerFound && !verifyScanAttempted) {
            verifyScanAttempted = true;
            scanForPinners();
          }
          return arguments[0];
        };
      });
    }
  });

  // Framework OkHttp pinner is available from the boot class path.
  safe('com.android.okhttp.CertificatePinner', function () {
    const Pinner = Java.use('com.android.okhttp.CertificatePinner');
    hookedPinners['com.android.okhttp.CertificatePinner'] = true;
    hookPinnerWrapper(Pinner, 'com.android.okhttp.CertificatePinner');
  });

  // Cleartext policy and certificate transparency checks.
  safe('NetworkSecurityPolicy', function () {
    const Policy = Java.use('android.security.NetworkSecurityPolicy');
    hookAllOverloads(Policy, 'isCleartextTrafficPermitted', function () {
      return true;
    });
    if (Policy.isCertificateTransparencyVerificationRequired) {
      hookAllOverloads(Policy, 'isCertificateTransparencyVerificationRequired', function () {
        return false;
      });
    }
  });

  // WebView SSL errors.
  safe('WebViewClient', function () {
    const WebViewClient = Java.use('android.webkit.WebViewClient');
    const onReceivedSslError = WebViewClient.onReceivedSslError;
    if (onReceivedSslError) {
      onReceivedSslError.overloads.forEach(function (overload) {
        overload.implementation = function (view, handler, error) {
          logOnce('WebViewClient.onReceivedSslError', 'WebViewClient.onReceivedSslError');
          handler.proceed();
        };
      });
    }
  });
});

// RegisterClass needs the app process fully initialized, so install the
// SSLContext hook shortly after the main thread resumes.
setTimeout(function () {
  Java.perform(function () {
    safe('SSLContext.init', function () {
      const X509TrustManager = Java.use('javax.net.ssl.X509TrustManager');
      const SSLContext = Java.use('javax.net.ssl.SSLContext');
      const PermissiveTrustManager = Java.registerClass({
        name: 'org.androidlab.PermissiveTrustManager',
        implements: [X509TrustManager],
        methods: {
          checkClientTrusted: function () {},
          checkServerTrusted: function () {},
          getAcceptedIssuers: function () {
            return [];
          },
        },
      });
      const init = SSLContext.init.overload(
        '[Ljavax.net.ssl.KeyManager;',
        '[Ljavax.net.ssl.TrustManager;',
        'java.security.SecureRandom'
      );
      init.implementation = function (keyManagers, trustManagers, secureRandom) {
        logOnce('SSLContext.init', 'SSLContext.init');
        return init.call(
          this,
          keyManagers,
          Java.array('javax.net.ssl.TrustManager', [PermissiveTrustManager.$new()]),
          secureRandom
        );
      };
      log('SSLContext hook installed');
    });
  });
}, 500);

// Scan immediately (late attach) and shortly after startup for apps that do
// pinning without Conscrypt.
setTimeout(function () {
  Java.perform(function () {
    safe('pinner attach scan', scanForPinners);
  });
}, 0);

setTimeout(function () {
  Java.perform(function () {
    safe('pinner pre-scan', scanForPinners);
  });
}, 1500);

// Native OpenSSL/BoringSSL verification symbols. Extra app libraries may be
// loaded after startup, so rescan once after launch.
const hookedAddresses = {};

function hookNativeSymbols() {
  const symbols = [
    { name: 'X509_verify_cert', onLeave: function (retval) { retval.replace(1); } },
    { name: 'SSL_get_verify_result', onLeave: function (retval) { retval.replace(0); } },
  ];
  Process.enumerateModules().forEach(function (mod) {
    symbols.forEach(function (symbol) {
      let address = null;
      try {
        address = mod.findExportByName(symbol.name);
      } catch (err) {
        return;
      }
      if (address === null) {
        return;
      }
      const key = symbol.name + ':' + address.toString();
      if (hookedAddresses[key]) {
        return;
      }
      try {
        Interceptor.attach(address, { onLeave: symbol.onLeave });
        hookedAddresses[key] = true;
        log('native hook ' + symbol.name + ' in ' + mod.name);
      } catch (err) {
        log('native hook ' + symbol.name + ' failed: ' + err);
      }
    });
  });
}

safe('native', hookNativeSymbols);
setTimeout(function () {
  safe('native-rescan', hookNativeSymbols);
}, 2000);
