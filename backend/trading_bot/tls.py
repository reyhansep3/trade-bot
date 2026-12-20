"""Verified HTTPS context for Python installations without a bundled CA file."""
from pathlib import Path
import ssl


def public_context() -> ssl.SSLContext:
    if ssl.get_default_verify_paths().cafile is None:
        system_bundle = Path('/etc/ssl/cert.pem')
        if system_bundle.is_file():
            return ssl.create_default_context(cafile=str(system_bundle))
    return ssl.create_default_context()
