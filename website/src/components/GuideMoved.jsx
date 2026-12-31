import {useEffect} from 'react';
import useBaseUrl from '@docusaurus/useBaseUrl';

/** Forward an address used by earlier guides to the page that covers the task now. */
export default function GuideMoved({to}) {
  const target = useBaseUrl(to);
  useEffect(() => window.location.replace(target), [target]);
  return null;
}
