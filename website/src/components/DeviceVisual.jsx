import React from 'react';
import useBaseUrl from '@docusaurus/useBaseUrl';
import screenshots from '../data/screenshotRevision.json';

export default function DeviceVisual({image, alt, className = ''}) {
 const url = useBaseUrl(image);
 const src = image.startsWith('/img/guide/') ? `${url}?v=${screenshots.revision}` : url;
 return <img className={`device-visual ${className}`} src={src} alt={alt} loading="lazy"/>;
}
